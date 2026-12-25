# 在 Windows runner 上检查跨设备同步：安装好的 PastePlus 和一台模拟的「另一台电脑」（tools/PastePlus.SyncPeer）
# 真实配对，互传文字、富文本、图片和文件，接收要先询问的大文件，重启后自动连上，停手后不再有自动发送。
# 再把线路变慢，看没传完的内容怎样在三种历史面板里占着位置、传完后换成真正的记录。
# 在每种面板里按住鼠标把卡片拖到设备上，拎起、靠近、移开、取消、发送和送到都要有回应；右键、多选和快捷键也各发一次。
# 两边都在这台机器上，走 127.0.0.1：局域网发现、防火墙和睡眠唤醒仍要用两台真机检查。
# 每个状态截一张图放进 -Out。结束时退出同步并删掉这次的数据，不影响后面的检查。
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Data,
    # 编译好的 PastePlus.SyncPeer.dll
    [Parameter(Mandatory)] [string] $Peer,
    [Parameter(Mandatory)] [string] $Out
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
. "$PSScriptRoot/crash-dumps.ps1"
Enable-CrashDumps
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SyncInput {
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    // GitHub 的 Windows 默认关着系统动画，不打开的话，倾斜、飞入这些都不会跑到。应用启动时读一次。
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint action, uint value, IntPtr data, uint flags);
    public static void Animate(bool isOn) { SystemParametersInfo(0x1043, 0, (IntPtr)(isOn ? 1 : 0), 3); }
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr window);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr window, IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr target, int x, int y, int width, int height, IntPtr source, int sx, int sy, uint op);
    [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr GetOpenClipboardWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, System.Text.StringBuilder text, int size);
    public static string Foreground { get { return Describe(GetForegroundWindow()); } }
    public static string ClipboardUser { get { return Describe(GetOpenClipboardWindow()); } }
    static string Describe(IntPtr window) {
        var title = new System.Text.StringBuilder(200); uint process;
        GetWindowText(window, title, 200); GetWindowThreadProcessId(window, out process);
        return window == IntPtr.Zero ? "没有" : title + " #" + process;
    }
    public static void Chord(params byte[] keys) {
        foreach (var key in keys) keybd_event(key, 0, 0, UIntPtr.Zero);
        Array.Reverse(keys);
        foreach (var key in keys) keybd_event(key, 0, 2, UIntPtr.Zero);
    }
    public static void Click(int x, int y) { Press(x, y, 2, 4); }
    public static void RightClick(int x, int y) { Press(x, y, 8, 16); }
    public static void CtrlClick(int x, int y) {
        keybd_event(0x11, 0, 0, UIntPtr.Zero); Click(x, y); System.Threading.Thread.Sleep(40); keybd_event(0x11, 0, 2, UIntPtr.Zero);
    }
    public static void Down() { mouse_event(2, 0, 0, 0, UIntPtr.Zero); }
    public static void Up() { mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
    // SetCursorPos 不算真实输入，拖放收不到；按绝对坐标移动。
    public static void MoveTo(int x, int y, int width, int height) {
        mouse_event(0x8001, (x * 65536 + 32768) / width, (y * 65536 + 32768) / height, 0, UIntPtr.Zero);
    }
    static void Press(int x, int y, uint down, uint up) {
        SetCursorPos(x, y); System.Threading.Thread.Sleep(80);
        mouse_event(down, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(40);
        mouse_event(up, 0, 0, 0, UIntPtr.Zero);
    }
    public static void Wheel(int x, int y, int delta) {
        SetCursorPos(x, y); System.Threading.Thread.Sleep(40);
        mouse_event(0x0800, 0, 0, unchecked((uint)delta), UIntPtr.Zero);
    }
    // SRCCOPY | CAPTUREBLT：角落的卡片是分层窗口，也要截进来。
    public static void Blit(IntPtr target, int width, int height) {
        var screen = GetDC(IntPtr.Zero);
        BitBlt(target, 0, 0, width, height, screen, 0, 0, 0x40CC0020);
        ReleaseDC(IntPtr.Zero, screen);
    }
}
'@

$ctrl = 0x11; $keyC = 0x43
$settings = '^PastePlus (设置|Settings)$'
$cards = '^PastePlus (同步|Sync)$'
$bar = '^PastePlus (发送到设备|Send to Device)$'
$UIA = [System.Windows.Automation.AutomationElement]
$Clipboard = [System.Windows.Forms.Clipboard]
$started = Get-Date
$work = Join-Path $(if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }) 'pasteplus 同步 测试'
$script:app = $null
$script:peerProcess = $null
$script:reading = $null
$script:peerStatus = $null
$script:peerPairing = $null
$script:peerLine = $null
$script:peerRoute = $null
$script:clips = New-Object System.Collections.Generic.List[object]
# 这台一共复制了几次，另一台就应该收到几份。
$script:copies = 0
$script:peerCopies = 0
$script:oldLogLength = 0
$script:logBeforeStart = 0

function Fail([string] $message) { throw "同步回归失败：$message" }
function Assert([bool] $condition, [string] $message) { if (-not $condition) { Fail $message }; Write-Host "ok  $message" }

# ───────────── 等待 ─────────────

# 这个脚本自己也有窗口、会占有剪贴板：等待时要处理窗口消息，否则 PastePlus 写剪贴板会被卡住。
function Wait-Briefly([int] $milliseconds) {
    $end = [Environment]::TickCount64 + $milliseconds
    do { [System.Windows.Forms.Application]::DoEvents(); [System.Threading.Thread]::Sleep(3) } while ([Environment]::TickCount64 -lt $end)
}

function Wait-Until([string] $what, [scriptblock] $test, [int] $timeoutMs = 15000) {
    $giveUpAt = [Environment]::TickCount64 + $timeoutMs
    while ($true) {
        if ($null -ne $script:peerProcess) { Read-Peer }
        $found = & $test
        if ($found) { return $found }
        if ([Environment]::TickCount64 -gt $giveUpAt) { Fail "等不到：$what" }
        Wait-Briefly 3
    }
}

# ───────────── 另一台电脑 ─────────────

function Start-Peer {
    $info = New-Object System.Diagnostics.ProcessStartInfo 'dotnet'
    $info.ArgumentList.Add((Resolve-Path $Peer).Path)
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true
    $script:peerProcess = [System.Diagnostics.Process]::Start($info)
}

function Send-Peer([hashtable] $command) {
    # 只用 ASCII，中文不会受控制台代码页影响。
    $script:peerProcess.StandardInput.WriteLine(($command | ConvertTo-Json -Compress -Depth 5 -EscapeHandling EscapeNonAscii))
    $script:peerProcess.StandardInput.Flush()
}

# 读完它已经发来的消息，不等待。
function Read-Peer {
    while ($true) {
        if ($null -eq $script:reading) { $script:reading = $script:peerProcess.StandardOutput.ReadLineAsync() }
        if (-not $script:reading.IsCompleted) { return }
        $line = $script:reading.Result
        $script:reading = $null
        if ($null -eq $line) { Fail '模拟的另一台电脑退出了' }
        $message = $line | ConvertFrom-Json
        if ($message.event -eq 'failed') { Fail "模拟的另一台电脑出错：$($message.reason)" }
        if ($message.event -eq 'log') {
            Write-Host "    另一台：$($message.text)"
            if ($message.text -match 'connected #\d+ .* via (\w+)') { $script:peerRoute = $Matches[1] }
        }
        if ($message.event -eq 'line') { $script:peerLine = $message.port }
        if ($message.event -eq 'status') { $script:peerStatus = $message }
        if ($message.event -eq 'pairing') { $script:peerPairing = $message }
        if ($message.event -eq 'clip') { $script:clips.Add($message) }
    }
}

function Test-Connected { @($script:peerStatus.devices | Where-Object { $_.isConnected }).Count -gt 0 }

# ───────────── 界面 ─────────────

function Snap([string] $name, [int] $settle = 500) {
    Wait-Briefly $settle
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $hdc = $graphics.GetHdc()
    [SyncInput]::Blit($hdc, $bounds.Width, $bounds.Height)
    $graphics.ReleaseHdc($hdc); $graphics.Dispose()
    $bitmap.Save((Join-Path $Out "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
    Write-Host "snapshot $name"
}

function Assert-Alive {
    $script:app.Refresh()
    if ($script:app.HasExited) { Fail "PastePlus 退出了，退出代码 $($script:app.ExitCode)" }
}

function Find-Element([string] $inWindow, [string] $named, [int] $timeoutMs = 8000, [switch] $Button) {
    $byProcess = New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $script:app.Id)
    $giveUpAt = [Environment]::TickCount64 + $timeoutMs
    do {
        foreach ($window in $UIA::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $byProcess)) {
            try {
                if ($window.Current.Name -notmatch $inWindow) { continue }
                foreach ($element in $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
                    if ($element.Current.Name -notmatch $named) { continue }
                    if ($Button -and $element.Current.ControlType -ne [System.Windows.Automation.ControlType]::Button) { continue }
                    return $element
                }
            } catch { } # 找的时候界面刚好刷新，重新找一遍
        }
        Assert-Alive
        Wait-Briefly 100
    } while ([Environment]::TickCount64 -lt $giveUpAt)
    return $null
}

function Require-Element([string] $inWindow, [string] $named, [string] $message, [int] $timeoutMs = 8000) {
    $element = Find-Element $inWindow $named $timeoutMs
    Assert ($null -ne $element) $message
    return $element
}

# 设备本身就是按钮，点了弹出改名、换颜色的小卡片：最左边的是这台电脑，最右边的是另一台。
function Open-DeviceEditor([switch] $Peer) {
    $byProcess = New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $script:app.Id)
    $buttons = @($UIA::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $byProcess) | Where-Object { $_.Current.Name -match $settings } | ForEach-Object {
        $_.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    } | Where-Object { $_.Current.HelpText -match '^(改名、换颜色|Rename or Change Color)$' -and $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button } |
        Sort-Object { $_.Current.BoundingRectangle.X })
    Assert ($buttons.Count -eq 2) '两台设备都可以点开'
    $button = if ($Peer) { $buttons[-1] } else { $buttons[0] }
    $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    Wait-Briefly 600
}

function Press([string] $named) {
    $button = Find-Element $settings $named -Button
    if ($null -eq $button) { Fail "设置页里没有按钮 $named" }
    $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}

# 有些地方只能用鼠标点，例如角落的卡片不抢焦点，没传完的内容也不是按钮。
function Click-Element($element, [switch] $Right) {
    $area = $element.Current.BoundingRectangle
    $x = [int]($area.X + $area.Width / 2); $y = [int]($area.Y + $area.Height / 2)
    if ($Right) { [SyncInput]::RightClick($x, $y) } else { [SyncInput]::Click($x, $y) }
}

function Click-Card([string] $named) { Click-Element (Require-Element $cards $named "卡片上有 $named") }

# ───────────── 按住鼠标拖 ─────────────

function Move-Mouse([int] $x, [int] $y, [int] $steps = 14) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $from = [System.Windows.Forms.Cursor]::Position
    for ($step = 1; $step -le $steps; $step++) {
        [SyncInput]::MoveTo([int]($from.X + ($x - $from.X) * $step / $steps), [int]($from.Y + ($y - $from.Y) * $step / $steps), $bounds.Width, $bounds.Height)
        Wait-Briefly 15
    }
}

function Move-Onto($element) {
    $area = $element.Current.BoundingRectangle
    Move-Mouse ([int]($area.X + $area.Width / 2)) ([int]($area.Y + $area.Height / 2))
}

# 按住一张卡片，移开一小段，直到设备出现。返回那台设备。
function Lift-Card([string] $panel, [string] $named, [string] $what) {
    Move-Onto (Require-Element $panel $named "${what}：找到要拖的卡片")
    Wait-Briefly 150
    [SyncInput]::Down()
    Wait-Briefly 60
    $from = [System.Windows.Forms.Cursor]::Position
    Move-Mouse ($from.X + 36) ($from.Y - 30) 8
    $chip = Require-Element $bar '^办公室的电脑' "${what}：拎起后设备出现在工具栏上"
    Wait-Briefly 350
    return $chip
}

function Wait-BarGone([string] $what) { [void](Wait-Until "${what}：工具栏回来" { $null -eq (Find-Element $bar '办公室的电脑' 1) } 8000) }

function Wait-Clips([int] $count, [string] $what) {
    [void](Wait-Until $what { $script:clips.Count -ge $count } 30000)
    Assert ($script:clips[$script:clips.Count - 1].isDirect -eq $true) $what
}

# 每一种面板都走一遍：拎起、靠近、移开、按 Esc，再拖一次松手，进度转到卡片上，送到。
function Test-Drag([string] $style, [string] $panel, [string] $name, [string] $file) {
    $before = $script:clips.Count
    $chip = Lift-Card $panel $name $style
    Snap "40-send-lift-$style"
    $away = [System.Windows.Forms.Cursor]::Position
    Move-Onto $chip
    [void](Require-Element $bar '^松手发送$' "${style}：停在设备上，写着松手发送")
    Snap "41-send-over-$style"
    Move-Mouse $away.X $away.Y
    [void](Require-Element $bar '^拖到这里发送$' "${style}：移开后变回来")
    [SyncInput]::Chord(0x1B)
    Wait-BarGone "${style}：按 Esc"
    [SyncInput]::Up()
    Snap "42-send-cancelled-$style"
    [void](Require-Element $panel $name "${style}：取消后卡片还在，面板没有收起")
    # 面板没了而拖拽还在继续的话，松手会把文件放到下面的桌面上。
    Assert (-not (Get-ChildItem ([Environment]::GetFolderPath('Desktop')) -Filter "$name*")) "${style}：取消后没有把文件放到别处"

    Send-Peer @{ do = 'speed'; rate = 400KB }
    Move-Onto (Lift-Card $panel $name "${style}：再拖一次")
    [void](Require-Element $bar '^松手发送$' "${style}：又停在设备上")
    [SyncInput]::Up()
    Snap "43-send-flight-$style" 130
    [void](Require-Element $bar '^正在发送' "${style}：松手后设备上写着正在发送" 2000)
    Snap "43-send-progress-$style"
    Wait-BarGone "${style}：大文件"
    [void](Require-Element $panel '\d%$' "${style}：进度转到原来的卡片上")
    Snap "44-send-card-$style"
    Send-Peer @{ do = 'speed' }
    Wait-Clips ($before + 1) "${style}：另一台收到指定发给它的内容"
    # 列表里的一行位置小，只打勾，不写字。
    if ($style -ne 'cursor') { [void](Require-Element $panel '^已送到$' "${style}：卡片上写着已送到" 2000) }
    Snap "45-send-delivered-$style"
    Assert ($script:clips.Count -eq $before + 1) "${style}：取消的那次没有发出去"
    Assert ((Get-FileHash -LiteralPath $script:clips[$before].files[0]).Hash -eq (Get-FileHash -LiteralPath $file).Hash) "${style}：发过去的内容一致"
}

# 晾衣架松在别处：任务栏上等于放回去；不接收拖放的应用照样粘贴进去。两种都不收起晾衣架。
function Test-DropElsewhere([string] $panel, [string] $named) {
    Move-Mouse ($editor.Left + 180) ($editor.Top + 90)
    $box.Clear()
    $editor.Show()
    Wait-Briefly 600
    Start-Process $Exe
    Wait-Briefly 1200

    $sequence = [SyncInput]::GetClipboardSequenceNumber()
    [void](Lift-Card $panel $named '松在任务栏上')
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    Move-Mouse ([int]($bounds.Width * 0.6)) ($bounds.Bottom - 12)
    [SyncInput]::Up()
    [void](Require-Element $panel '^已取消拖放$' '松在任务栏上：写着已取消' 2000)
    Snap '45-drop-taskbar'
    Wait-BarGone '松在任务栏上'
    Wait-Briefly 1500
    [void](Require-Element $panel $named '松在任务栏上：晾衣架没有收起')
    Assert ([SyncInput]::GetClipboardSequenceNumber() -eq $sequence) '松在任务栏上：没有动剪贴板'

    [void](Lift-Card $panel $named '松在不接收拖放的应用上')
    Move-Mouse ($editor.Left + 180) ($editor.Top + 90)
    [SyncInput]::Up()
    [void](Wait-Until '不接收拖放的应用：内容粘贴进去了' { $box.Text -eq $named } 5000)
    Wait-Briefly 1500
    Snap '45-drop-paste'
    [void](Require-Element $panel $named '不接收拖放的应用：晾衣架没有收起')
    $editor.Hide()
}

function Scroll-Page([int] $delta) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    for ($step = 0; $step -lt 15; $step++) { [SyncInput]::Wheel([int]($bounds.Width * 0.6), [int]($bounds.Height / 2), $delta); Wait-Briefly 40 }
}

# ───────────── PastePlus ─────────────

function Stop-App {
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
}

function Start-App {
    $script:logBeforeStart = (Read-AppLog).Length
    $script:app = Start-Process $Exe -ArgumentList '--autostart' -PassThru
}

function Show-SyncPage {
    # 等它先启动好：两个进程同时起来时，先抢到的留下，我们盯着的那个可能会自己退出。
    [void](Wait-Until 'PastePlus 启动' { $log = Read-AppLog; $log.Length -gt $script:logBeforeStart -and $log.Substring($script:logBeforeStart).Contains('启动，数据位置') } 30000)
    # 刚启动的 PastePlus 可能还没准备好接收命令，没打开就再说一次。
    for ($try = 1; $try -le 5; $try++) {
        Start-Process $Exe -ArgumentList '--settings', 'sync'
        $page = Find-Element $settings '跨设备剪贴板|Clipboard Across Devices|我的设备|My Devices' 4000
        if ($null -ne $page) { break }
    }
    Assert ($null -ne $page) '打开了同步页'
    Wait-Briefly 800
}

function Set-Setting([string] $name, [string] $value) {
    # 以 [ 开头的是一份列表，其余的是普通文字。
    python -I -c @"
import json, sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
row = db.execute('SELECT payload FROM settings WHERE id = 1').fetchone()
data = json.loads(row[0]) if row else {}
data[sys.argv[2]] = json.loads(sys.argv[3]) if sys.argv[3].startswith('[') else sys.argv[3]
db.execute('INSERT OR REPLACE INTO settings(id, payload, updated_at) VALUES(1, ?, ?)', (json.dumps(data).encode(), time.time()))
db.commit()
"@ (Join-Path $Data 'database.sqlite3') $name $value
    if ($LASTEXITCODE -ne 0) { Fail "无法更改设置 $name" }
}

# 这次运行期间的日志。前面几步检查用的是同一个数据目录，它们留下的不算。
function Read-AppLog {
    $text = @(Get-ChildItem (Join-Path $Data 'Logs') -Filter 'pasteplus-*.log' -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object {
        $stream = [IO.File]::Open($_.FullName, 'Open', 'Read', 'ReadWrite'); $reader = New-Object IO.StreamReader $stream
        $reader.ReadToEnd(); $reader.Dispose()
    }) -join ''
    return $text.Substring([Math]::Min($script:oldLogLength, $text.Length))
}

# ───────────── 剪贴板 ─────────────

$editor = New-Object System.Windows.Forms.Form
$editor.Text = '另一个应用'; $editor.TopMost = $true; $editor.StartPosition = 'Manual'
$editor.Location = New-Object System.Drawing.Point 10, 10; $editor.Size = New-Object System.Drawing.Size 360, 160
$box = New-Object System.Windows.Forms.TextBox
$box.Multiline = $true; $box.Dock = 'Fill'
$editor.Controls.Add($box)
# 先显示一次。用鼠标点过 PastePlus 之后，系统不再让后台程序新开的窗口置顶，它会被设置窗口压住，点不到。
$editor.Show(); $editor.Hide()

# 和人的操作一样：切到另一个应用里点一下，再复制。
function Use-Editor {
    $editor.Show()
    Wait-Briefly 150
    [SyncInput]::Click($editor.Left + 180, $editor.Top + 90)
    Wait-Briefly 150
}

function Copy-Text([string] $value) {
    Use-Editor
    $box.Text = $value; $box.SelectAll()
    Wait-Briefly 50
    $sequence = [SyncInput]::GetClipboardSequenceNumber()
    $before = [SyncInput]::Foreground
    [SyncInput]::Chord($ctrl, $keyC)
    try { [void](Wait-Until '复制成功' { [SyncInput]::GetClipboardSequenceNumber() -ne $sequence } 3000) }
    catch {
        Write-Host "    按键前的前台窗口：$before；现在：$([SyncInput]::Foreground)；输入框有焦点：$($box.Focused)；正在用剪贴板的：$([SyncInput]::ClipboardUser)"
        throw
    }
    $script:copiedAt = [Diagnostics.Stopwatch]::GetTimestamp()
    $script:copies++
}

function Copy-Object([System.Windows.Forms.DataObject] $object) {
    Use-Editor
    $script:copiedAt = [Diagnostics.Stopwatch]::GetTimestamp()
    $Clipboard::SetDataObject($object, $true)
    $script:copies++
}

# 等另一台收到刚才复制的内容。
function Receive-Clip([string] $what) {
    $clip = Wait-Until $what { if ($script:clips.Count -ge $script:copies) { $script:clips[$script:clips.Count - 1] } }
    $script:latency = [Diagnostics.Stopwatch]::GetElapsedTime($script:copiedAt).TotalMilliseconds
    $editor.Hide()
    return $clip
}

# 在另一台上复制，等它写进这台的剪贴板。
function Copy-OnPeer([hashtable] $content) {
    $sequence = [SyncInput]::GetClipboardSequenceNumber()
    $script:peerCopies++
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Send-Peer (@{ do = 'copy' } + $content)
    [void](Wait-Until '写进剪贴板' { [SyncInput]::GetClipboardSequenceNumber() -ne $sequence })
    $script:latency = $clock.Elapsed.TotalMilliseconds
    Wait-Briefly 60
}

# 别的程序正好也在读时，会暂时读不到。普通应用都会再试几次，这里也一样。
function Read-Clipboard([scriptblock] $read) {
    for ($try = 0; $try -lt 10; $try++) {
        $value = & $read
        if ($value) { if ($try -gt 0) { Write-Host "    第 $($try + 1) 次才读到剪贴板" }; return $value }
        Wait-Briefly 50
    }
}

function Assert-SameText([string] $actual, [string] $expected, [string] $message) {
    if ($actual -cne $expected) { Write-Host "    应为：$expected"; Write-Host "    实际：$actual" }
    Assert ($actual -ceq $expected) $message
}

function Get-Hashes([string] $root) {
    @(Get-ChildItem -LiteralPath $root -Recurse -Force | Sort-Object FullName | ForEach-Object {
        $name = [IO.Path]::GetRelativePath($root, $_.FullName)
        if ($_.PSIsContainer) { "$name\" } else { "$name $((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash)" }
    }) -join "`n"
}

function New-TestPng([System.Drawing.Color] $color) {
    $bitmap = New-Object System.Drawing.Bitmap 220, 140
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap); $graphics.Clear($color); $graphics.Dispose()
    $bitmap.SetPixel(3, 5, [System.Drawing.Color]::Black)
    $stream = New-Object IO.MemoryStream
    $bitmap.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png); $bitmap.Dispose()
    return , $stream.ToArray()
}

function Read-Image([byte[]] $bytes) { [System.Drawing.Image]::FromStream((New-Object IO.MemoryStream (, $bytes))) }

function Assert-TestImage([System.Drawing.Image] $image, [System.Drawing.Color] $color, [string] $message) {
    if ($null -eq $image) { Fail "${message}：没有图片" }
    $picture = New-Object System.Drawing.Bitmap $image
    $isSame = $picture.Width -eq 220 -and $picture.Height -eq 140 -and
        $picture.GetPixel(100, 100).ToArgb() -eq $color.ToArgb() -and $picture.GetPixel(3, 5).ToArgb() -eq [System.Drawing.Color]::Black.ToArgb()
    if (-not $isSame) {
        $picture.Save((Join-Path $Out '98-sync-image.png'), [System.Drawing.Imaging.ImageFormat]::Png)
        $others = foreach ($y in 0..($picture.Height - 1)) { foreach ($x in 0..($picture.Width - 1)) { $pixel = $picture.GetPixel($x, $y); if ($pixel.ToArgb() -ne $color.ToArgb()) { "($x, $y) $($pixel.Name)" } } }
        Write-Host "    $($picture.Width)×$($picture.Height)，$($image.PixelFormat)，$($image.HorizontalResolution) dpi；(100, 100) $($picture.GetPixel(100, 100).Name)；和底色不同的点：$(@($others).Count) 个，$(@($others) | Select-Object -First 12)"
    }
    Assert $isSame $message
    $picture.Dispose()
}

$shell = New-Object -ComObject Shell.Application
try {
    # 重启后的 PastePlus 不在前台，设置窗口会开在终端后面，截图里就看不到。
    $shell.MinimizeAll()
    # runner 开机时弹出的分页文件提示不能最小化，会挡住设置窗口；点关闭又会打开「性能选项」，所以直接结束它。
    $byName = New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, 'System Properties')
    $UIA::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $byName) | ForEach-Object { Stop-Process -Id $_.Current.ProcessId -Force }
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    New-Item -ItemType Directory -Force $work | Out-Null
    $received = Join-Path $Data 'Sync'

    # 1. 从这台电脑开始
    [SyncInput]::Animate($true)
    Stop-App
    $script:oldLogLength = (Read-AppLog).Length
    Remove-Item $received -Recurse -Force -ErrorAction SilentlyContinue
    Start-App
    Show-SyncPage
    Assert (-not (Test-Path $received)) '没有开始同步时，不创建任何文件'
    Snap '20-sync-start'
    Press '^(从这台电脑开始|Start with This Computer)$'
    [void](Require-Element $settings '^(我的设备|My Devices)$' '开始同步')
    [void](Wait-Until '保存密钥' { Test-Path (Join-Path $received 'sync-secrets.bin') })
    [void](Wait-Until '监听端口' { Get-NetTCPConnection -LocalPort 47823 -State Listen -ErrorAction SilentlyContinue })
    Assert $true '密钥已保存，正在监听'
    Snap '21-sync-ready'

    # 2. 另一台电脑来配对，两边核对数字
    Press '^(添加设备|Add Device)$'
    [void](Require-Element $settings '正在等待另一台电脑|Waiting for the other computer' '等待添加设备')
    Snap '22-sync-waiting'
    Start-Peer
    Send-Peer @{ do = 'open'; directory = (Join-Path $work 'peer'); name = '办公室的电脑'; limit = 1GB; sharesAddresses = $false }
    # 正式版不理会从本机回环来的连接，所以和用户手动输入一样，用页面上写的地址。
    $hint = Require-Element $settings '输入这台电脑的地址|enter this computer.s address' '页面上写着这台电脑的地址'
    # 中间隔一条线路，后面要让它变慢。
    Send-Peer @{ do = 'line'; host = [regex]::Match($hint.Current.Name, '\d+(\.\d+){3}').Value; port = 47823 }
    Send-Peer @{ do = 'pair'; port = (Wait-Until '接好线路' { $script:peerLine }) }
    $digits = Wait-Until '另一台显示数字' { $script:peerPairing.digits }
    [void](Require-Element $settings "^$($digits.ToCharArray() -join ' ')$" "两边的数字一致：$digits")
    Snap '23-sync-digits'
    Send-Peer @{ do = 'confirm' }
    Press '^(一样|They Match)$'
    [void](Wait-Until '连上' { Test-Connected })
    [void](Require-Element $settings '已经和「办公室的电脑」连上|Connected to “办公室的电脑”' '配对完成')
    Snap '24-sync-connected'
    Press '^(好|OK)$'

    # 改名、换颜色，另一台也跟着变
    Open-DeviceEditor
    Snap '24-sync-edit-own'
    Assert ($null -eq (Find-Element $settings '^(移除这台设备|Remove This Device)$' 500)) '这台电脑自己不能移除'
    $name = Require-Element $settings '^(设备名称|Device Name)$' '这台电脑可以改名'
    $name.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('书房的电脑')
    Press '^(完成|Done)$'
    [void](Wait-Until '另一台看到新名字' { $script:peerStatus.devices[0].name -eq '书房的电脑' })
    Assert ($script:peerStatus.color -ne $script:peerStatus.devices[0].color) '两台设备的颜色不一样'
    Open-DeviceEditor -Peer
    Assert ($null -ne (Find-Element $settings '^(移除这台设备|Remove This Device)$')) '另一台可以移除'
    Press '^(紫色|Purple)$'
    [void](Wait-Until '另一台换了颜色' { $script:peerStatus.color -eq 3 })
    Snap '24-sync-edit'
    Press '^(完成|Done)$'
    $windowOfPage = $UIA::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children, (New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, $(if (Find-Element '^PastePlus Settings$' '.' 1) { 'PastePlus Settings' } else { 'PastePlus 设置' }))))
    Assert (-not $windowOfPage.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Current.IsTopmost) '设置窗口不会一直盖在别的应用上面'
    Scroll-Page -120
    Snap '25-sync-page-bottom'

    # 3. 文字，两个方向各 5 次
    $times = @()
    foreach ($index in 1..5) {
        $text = "这台复制的 $index 😀`r`n第二行"
        Copy-Text $text
        $clip = Receive-Clip "另一台收到文字 $index"
        $times += $script:latency
        if ($clip.text -cne $text.Replace("`r`n", "`n")) { Fail "另一台收到的文字不对：$($clip.text)" }
    }
    Write-Host "ok  这台复制，另一台收到：$(($times | ForEach-Object { '{0:N0}' -f $_ }) -join ' / ') 毫秒，来源「$($clip.name) · $($clip.application)」"
    $times = @()
    foreach ($index in 1..5) {
        Copy-OnPeer @{ kind = 'text'; text = "另一台复制的 $index 😀`n第二行" }
        $times += $script:latency
        Assert-SameText (Read-Clipboard { $Clipboard::GetText() }) "另一台复制的 $index 😀`r`n第二行" "文字 $index 可以粘贴"
    }
    Write-Host "ok  另一台复制，这台能粘贴：$(($times | ForEach-Object { '{0:N0}' -f $_ }) -join ' / ') 毫秒"

    # 4. 富文本
    $utf8 = [Text.Encoding]::UTF8
    Copy-OnPeer @{
        kind = 'text'; text = '粗体 链接'
        html = [Convert]::ToBase64String($utf8.GetBytes('<b>粗体</b> <a href="https://example.com">链接</a>'))
        rtf = [Convert]::ToBase64String($utf8.GetBytes('{\rtf1\ansi {\b bold} link}'))
    }
    Assert-SameText (Read-Clipboard { $Clipboard::GetText() }) '粗体 链接' '富文本带有普通文字'
    Assert ((Read-Clipboard { $Clipboard::GetText([System.Windows.Forms.TextDataFormat]::Html) }) -match '<b>粗体</b>') '富文本带有 HTML，中文正常'
    Assert ((Read-Clipboard { $Clipboard::GetText([System.Windows.Forms.TextDataFormat]::Rtf) }) -match '\\b bold') '富文本带有 RTF'
    $rich = New-Object System.Windows.Forms.DataObject
    $rich.SetText('bold 粗体'); $rich.SetText('{\rtf1\ansi {\b bold}}', [System.Windows.Forms.TextDataFormat]::Rtf)
    Copy-Object $rich
    $clip = Receive-Clip '另一台收到富文本'
    Assert ($clip.text -ceq 'bold 粗体' -and $clip.rtf -and $utf8.GetString([Convert]::FromBase64String($clip.rtf)) -match '\\b bold') '发出的富文本带有 RTF'

    # 5. 图片
    $green = [System.Drawing.Color]::FromArgb(255, 40, 160, 90)
    Copy-OnPeer @{ kind = 'image'; image = [Convert]::ToBase64String((New-TestPng $green)); imageType = 'image/png'; fingerprint = 'i220x140.0000' }
    Assert-TestImage (Read-Clipboard { $Clipboard::GetImage() }) $green '收到的图片可以粘贴'
    $blue = [System.Drawing.Color]::FromArgb(255, 30, 90, 200)
    $picture = New-Object System.Windows.Forms.DataObject
    $picture.SetImage((Read-Image (New-TestPng $blue)))
    Copy-Object $picture
    $clip = Receive-Clip '另一台收到图片'
    Assert ($clip.kind -eq 'image') '另一台收到的是图片'
    Assert-TestImage (Read-Image ([Convert]::FromBase64String($clip.image))) $blue '发出的图片不变'

    # 6. 文件和文件夹
    foreach ($side in '这台', '另一台') {
        $folder = Join-Path $work "$side 的资料"
        New-Item -ItemType Directory -Force (Join-Path $folder '子文件夹/空的') | Out-Null
        [IO.File]::WriteAllText((Join-Path $folder '说明 é.txt'), "$side 的说明")
        [IO.File]::WriteAllBytes((Join-Path $folder '子文件夹/数据.bin'), [Security.Cryptography.RandomNumberGenerator]::GetBytes(3MB))
        [IO.File]::WriteAllText((Join-Path $work "$side 的报告.txt"), "$side 的报告")
    }
    $download = Join-Path $work '另一台 的报告.txt'
    Set-Content -LiteralPath $download -Stream 'Zone.Identifier' -Value "[ZoneTransfer]`r`nZoneId=3"
    Copy-OnPeer @{ kind = 'files'; files = @($download, (Join-Path $work '另一台 的资料')) }
    $files = @(Read-Clipboard { $Clipboard::GetFileDropList() })
    Assert ($files.Count -eq 2 -and $files[0] -like "$received\*") "收到 2 项文件：$($files -join '，')"
    Assert-SameText ([IO.File]::ReadAllText($files[0])) '另一台 的报告' '收到的文件内容一致'
    Assert ((Get-Hashes $files[1]) -ceq (Get-Hashes (Join-Path $work '另一台 的资料'))) '收到的文件夹内容一致，包括空文件夹'
    Assert ((Get-Content -LiteralPath $files[0] -Stream 'Zone.Identifier' -Raw) -match 'ZoneId=3') '来自互联网的文件保留标记'
    $drop = New-Object System.Windows.Forms.DataObject
    $list = New-Object System.Collections.Specialized.StringCollection
    [void]$list.Add((Join-Path $work '这台 的报告.txt')); [void]$list.Add((Join-Path $work '这台 的资料'))
    $drop.SetFileDropList($list)
    Copy-Object $drop
    $clip = Receive-Clip '另一台收到文件'
    Assert ($clip.files.Count -eq 2 -and (Get-Hashes $clip.files[1]) -ceq (Get-Hashes (Join-Path $work '这台 的资料'))) '发出的文件夹内容一致'

    # 7. 超过上限的文件先询问，再接收
    $big = Join-Path $work '发布会素材.zip'
    $stream = [IO.File]::Create($big)
    $block = [Security.Cryptography.RandomNumberGenerator]::GetBytes(50MB)
    foreach ($index in 1..16) { $block[0] = $index; $stream.Write($block, 0, $block.Length) }
    $stream.Dispose()
    $sequence = [SyncInput]::GetClipboardSequenceNumber()
    $script:peerCopies++
    Send-Peer @{ do = 'copy'; kind = 'files'; files = @($big) }
    [void](Require-Element $cards '来自「办公室的电脑」|From “办公室的电脑”' '大文件先问要不要接收')
    Snap '26-sync-offer'
    Assert ([SyncInput]::GetClipboardSequenceNumber() -eq $sequence) '还没接收时不动剪贴板'
    Click-Card '^(接收|Receive)$'
    # 磁盘快的机器上可能一眨眼就传完，看不到进度不算失败。
    if ($null -ne (Find-Element $cards '正在接收|Receiving' 2000)) { Snap '27-sync-progress' } else { Write-Host '    没来得及看到接收进度' }
    [void](Wait-Until '大文件写进剪贴板' { [SyncInput]::GetClipboardSequenceNumber() -ne $sequence } 60000)
    [void](Require-Element $cards '已收到，可以粘贴了|Ready to paste' '大文件收完')
    Snap '28-sync-done'
    $files = @(Read-Clipboard { $Clipboard::GetFileDropList() })
    Assert ((Get-FileHash -LiteralPath $files[0]).Hash -eq (Get-FileHash -LiteralPath $big).Hash) '大文件内容一致'

    # 8. 停手以后，两边都不再有动静
    $sequence = [SyncInput]::GetClipboardSequenceNumber()
    Wait-Briefly 10000
    Read-Peer
    Assert ([SyncInput]::GetClipboardSequenceNumber() -eq $sequence) '停手 10 秒，剪贴板没有再变'
    Assert ($script:clips.Count -eq $script:copies) "收到的内容没有被发回去（这台复制 $($script:copies) 次，另一台收到 $($script:clips.Count) 份）"

    # 9. 另一台离开又回来；这台重启后自动连上
    Send-Peer @{ do = 'stop' }
    [void](Require-Element $settings '那边关了同步|Sync is off there' '另一台退出后写明原因')
    Scroll-Page 120
    Snap '29-sync-offline'
    Send-Peer @{ do = 'start' }
    [void](Wait-Until '重新连上' { Test-Connected })
    Stop-App
    Set-Setting 'language' 'zh-Hans'
    [void](Wait-Until '另一台发现断开' { -not (Test-Connected) })
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Start-App
    [void](Wait-Until '重启后连上' { Test-Connected } 30000)
    Write-Host "ok  重启后 $('{0:N1}' -f $clock.Elapsed.TotalSeconds) 秒连上（包括启动）"
    Copy-OnPeer @{ kind = 'text'; text = '重启后另一台复制的' }
    Assert-SameText (Read-Clipboard { $Clipboard::GetText() }) '重启后另一台复制的' '重启后能收到'
    Copy-Text '重启后这台复制的'
    Assert-SameText (Receive-Clip '重启后另一台收到').text '重启后这台复制的' '重启后能发出'
    Show-SyncPage
    Snap '30-sync-chinese'
    Scroll-Page -120
    Snap '31-sync-chinese-bottom'

    # 10. 慢线路上的大内容：在三种历史面板里都先占着位置，传完后换成真正的记录。默认的卡片栏放在最后，不用再改回来
    foreach ($style in 'cursor', 'clothesline', 'cards') {
        $name = "会议录像-$style"
        $video = Join-Path $work "$name.mp4"
        Stop-App
        Set-Setting 'historyPanelStyle' $style
        # 托盘列表这一遍看「减弱动态效果」的样子
        [SyncInput]::Animate($style -ne 'cursor')
        [void](Wait-Until '另一台发现断开' { -not (Test-Connected) })
        Start-App
        [void](Wait-Until '重启后连上' { Test-Connected } 30000)
        # 另一台自己重连时拨的是这台的真实地址。再拨一次中间那条线路，新拨通的会换掉旧的，之后就能变慢了。
        $script:peerRoute = $null
        Send-Peer @{ do = 'connect'; port = $script:peerLine }
        [void](Wait-Until '换到能变慢的线路' { $script:peerRoute -eq 'Loopback' })
        Send-Peer @{ do = 'speed'; rate = 150KB }

        [IO.File]::WriteAllBytes($video, [Security.Cryptography.RandomNumberGenerator]::GetBytes(3MB))
        $sequence = [SyncInput]::GetClipboardSequenceNumber()
        $script:peerCopies++
        Send-Peer @{ do = 'copy'; kind = 'files'; files = @($video) }
        [void](Require-Element $cards '正在接收 · 办公室的电脑' "${style}：角落里有进度")
        $panel = if ($style -eq 'cursor') { '^PastePlus 托盘$' } else { '^PastePlus$' }
        Start-Process $Exe
        $locked = Require-Element $panel '^正在接收' "${style}：没传完的内容占着位置"
        Wait-Briefly 800 # 等入场动画放完，不然会点偏
        if ($style -ne 'cursor') {
            Click-Element $locked
            [void](Require-Element $panel "「$name.mp4」还没传完" "${style}：点一下会说明还没传完")
        }
        Snap "33-sync-locked-$style"
        Assert ([SyncInput]::GetClipboardSequenceNumber() -eq $sequence) "${style}：没传完时不动剪贴板"
        [void](Wait-Until "${style}：传完" { [SyncInput]::GetClipboardSequenceNumber() -ne $sequence } 90000)
        [void](Wait-Until "${style}：占着的位置让出来" { $null -eq (Find-Element $panel '^正在接收' 1) })
        [void](Require-Element $panel $name "${style}：换成了真正的记录")
        Snap "34-sync-arrived-$style"
        $files = @(Read-Clipboard { $Clipboard::GetFileDropList() })
        Assert ((Get-FileHash -LiteralPath $files[0]).Hash -eq (Get-FileHash -LiteralPath $video).Hash) "${style}：内容一致"
        Test-Drag $style $panel $name $video
        if ($style -eq 'clothesline') { Test-DropElsewhere $panel '重启后这台复制的' }
    }
    # 右键可以取消，取消后什么也不留下
    Send-Peer @{ do = 'speed'; rate = 150KB }
    $unwanted = Join-Path $work '不要的录像.mp4'
    [IO.File]::WriteAllBytes($unwanted, [Security.Cryptography.RandomNumberGenerator]::GetBytes(3MB))
    $sequence = [SyncInput]::GetClipboardSequenceNumber()
    Send-Peer @{ do = 'copy'; kind = 'files'; files = @($unwanted) }
    $locked = Require-Element $panel '^正在接收' '又有内容占着位置'
    Wait-Briefly 800
    Click-Element $locked -Right
    $cancel = Require-Element '' '^取消接收$' '右键菜单里有取消接收'
    Snap '35-sync-cancel'
    Click-Element $cancel
    [void](Wait-Until '取消后位置让出来' { $null -eq (Find-Element $panel '^正在接收' 1) })
    Assert ([SyncInput]::GetClipboardSequenceNumber() -eq $sequence) '取消的内容不进剪贴板'
    Send-Peer @{ do = 'speed' }

    # 11. 指定发送的其余几种方式，都在卡片栏里看
    $short = '重启后这台复制的'
    $sent = $script:clips.Count
    Move-Onto (Lift-Card $panel $short '一段文字')
    [SyncInput]::Up()
    Wait-Clips ($sent + 1) '一段文字：另一台收到'
    [void](Require-Element $bar '^已送到$' '一段文字：设备上写着已送到' 2000)
    Snap '46-send-text'
    Assert-SameText $script:clips[$sent].text $short '一段文字：内容一致'
    Wait-BarGone '一段文字'

    Click-Element (Require-Element $panel $short '找到要点右键的卡片') -Right
    $entry = Require-Element '' '^发送到「办公室的电脑」$' '右键菜单里有发送到设备'
    Snap '47-send-menu'
    Click-Element $entry
    Wait-Clips ($sent + 2) '右键：另一台收到'
    Snap '48-send-menu-sent'
    Wait-BarGone '右键'

    # 刚才右键的那张还选着，进入多选时会自动勾上，再点一张就是两条
    foreach ($named in @('会议录像-cursor')) {
        $area = (Require-Element $panel $named "勾选 $named").Current.BoundingRectangle
        [SyncInput]::CtrlClick([int]($area.X + $area.Width / 2), [int]($area.Y + $area.Height / 2))
        Wait-Briefly 300
    }
    [void](Require-Element $panel '^已选 2 条$' '两条都勾上了')
    [void](Require-Element $panel '^发送到「办公室的电脑」$' '多选条上有发送到设备')
    Snap '49-send-multi'
    Move-Onto (Lift-Card $panel $short '两条一起拖')
    [void](Require-Element $bar '^松手发送 2 条$' '两条一起拖：写着一共几条')
    Snap '50-send-multi-over'
    [SyncInput]::Up()
    Wait-Clips ($sent + 4) '两条一起拖：另一台都收到'
    Wait-BarGone '两条一起拖'
    [void](Wait-Until '发完后退出多选' { $null -eq (Find-Element $panel '^发送到「办公室的电脑」$' 1) } 3000)

    Send-Peer @{ do = 'receives'; on = $false }
    Wait-Briefly 800
    $chip = Lift-Card $panel $short '那边关了接收'
    [void](Require-Element $bar '^那边关了接收$' '设备上写着收不到的原因')
    Move-Onto $chip
    Snap '51-send-refused'
    [SyncInput]::Up()
    Wait-BarGone '那边关了接收'
    Send-Peer @{ do = 'receives'; on = $true }
    Send-Peer @{ do = 'stop' }
    [void](Wait-Until '另一台离线' { -not (Test-Connected) })
    [void](Lift-Card $panel $short '另一台离线')
    [void](Require-Element $bar '^(离线|那边关了同步)$' '离线的设备写着离线')
    Snap '52-send-offline'
    [SyncInput]::Chord(0x1B); [SyncInput]::Up()
    Wait-BarGone '另一台离线'
    Send-Peer @{ do = 'start' }
    [void](Wait-Until '重新连上' { Test-Connected } 30000)
    Assert ($script:clips.Count -eq $sent + 4) '收不到的时候什么也没发出去'

    # 拖进别的应用，文件就是文件
    $box.AllowDrop = $true
    $script:dropped = $null
    $box.add_DragEnter({ $_.Effect = 'Copy' })
    $box.add_DragDrop({ $script:dropped = $_.Data })
    $editor.Show()
    Start-Process $Exe
    Wait-Briefly 800
    [void](Lift-Card $panel '会议录像-cards' '拖进别的应用')
    Move-Mouse ($editor.Left + 180) ($editor.Top + 90)
    Snap '53-drag-out'
    [SyncInput]::Up()
    [void](Wait-Until '别的应用收到拖放' { $null -ne $script:dropped } 5000)
    $files = @($script:dropped.GetFileDropList())
    Assert ($files.Count -eq 1 -and $files[0] -like '*会议录像-cards*.mp4') "拖进别的应用的是文件：$($script:dropped.GetFormats() -join '，')"
    $editor.Hide()

    # 快捷键：面板没有打开，进度和结果写在屏幕角落
    Stop-App
    Set-Setting 'quickActions' '[{"id":"5E0E3C52-6D0B-4E9C-9B55-0C5F3C0B7A11","action":"sendToDevice","source":"text","position":1,"hotKey":{"keyCode":49,"modifierFlags":3}}]'
    [void](Wait-Until '另一台发现断开' { -not (Test-Connected) })
    Start-App
    [void](Wait-Until '重启后连上' { Test-Connected } 30000)
    Wait-Briefly 500
    [SyncInput]::Chord($ctrl, 0x12, 0x31)
    Wait-Clips ($sent + 5) '快捷键：另一台收到'
    [void](Require-Element $cards '^已送到「办公室的电脑」$' '快捷键：角落里写着已送到' 3000)
    Snap '54-send-shortcut'
    Start-Process $Exe -ArgumentList '--settings', 'hotkeys'
    # 自定义的快捷操作在最下面的「高级设置」里
    if ($null -eq (Find-Element $settings '^发送到设备$' 1500)) { Press '^高级设置$'; Wait-Briefly 500 }
    $choice = Require-Element $settings '^发送到设备$' '设置里能看到绑定的「发送到设备」'
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    for ($step = 0; $step -lt 60; $step++) {
        $area = $choice.Current.BoundingRectangle
        if (-not $area.IsEmpty -and $area.Bottom -lt $bounds.Height * 0.5) { break }
        [SyncInput]::Wheel([int]($bounds.Width * 0.6), [int]($bounds.Height / 2), -120)
        Wait-Briefly 60
    }
    Snap '55-send-shortcut-settings'

    # 12. 历史和日志
    $rows = @(python -I -X utf8 -c @"
import sqlite3, sys
for row in sqlite3.connect(sys.argv[1]).execute('''SELECT source_device_name || ' · ' || source_name, kind, preview FROM clipboard_records WHERE created_at >= ? ORDER BY created_at''', (float(sys.argv[2]),)):
    print(*(' '.join(str(value).split()) for value in row), sep=' | ')
"@ (Join-Path $Data 'database.sqlite3') (([DateTimeOffset]$started).ToUnixTimeMilliseconds() / 1000))
    $fromPeer = @($rows -like '办公室的电脑 · 测试应用 |*').Count
    if ($fromPeer -ne $script:peerCopies -or $rows.Count -ne $script:peerCopies + $script:copies) { $rows | ForEach-Object { Write-Host "    $_" } }
    Assert ($fromPeer -eq $script:peerCopies) "收到的 $($script:peerCopies) 份都记进了历史，写明了设备和应用（$fromPeer 条）"
    Assert ($rows.Count -eq $script:peerCopies + $script:copies) "两台一共复制 $($script:peerCopies + $script:copies) 次，历史没有多记（$($rows.Count) 条）"
    Assert-Alive
    $log = Read-AppLog
    $log -split "`n" | Where-Object { $_ -match '同步' } | Select-Object -Last 60 | Out-Host
    Assert ($log -notmatch '\[ERROR\]') '日志里没有错误'

    # 13. 另一台把这台移出同步
    Show-SyncPage
    Send-Peer @{ do = 'remove'; id = $script:peerStatus.devices[0].id }
    [void](Require-Element $settings '已被其他设备移出同步|was removed from sync' '被移出后有提示')
    Snap '36-sync-removed'
    Write-Host '同步回归通过'
}
catch {
    Write-Host "==== $_ ===="
    Write-Host $_.ScriptStackTrace
    try { Snap '99-sync-failed' } catch { }
    [SyncInput]::Up() # 可能正拖到一半
    if ($null -ne $script:app -and -not $script:app.HasExited) {
        $byProcess = New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $script:app.Id)
        foreach ($window in $UIA::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $byProcess)) {
            Write-Host "窗口「$($window.Current.Name)」$($window.Current.BoundingRectangle)"
            $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | Select-Object -First 90 |
                ForEach-Object { try { Write-Host "  $($_.Current.ControlType.ProgrammaticName) 「$($_.Current.Name)」 $($_.Current.BoundingRectangle)" } catch { } }
        }
    }
    Write-Host '==== 系统事件日志（崩溃 / 无响应） ===='
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $started } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -in 'Application Error', 'Application Hang', 'Windows Error Reporting', '.NET Runtime' } |
        ForEach-Object { "---- $($_.ProviderName) #$($_.Id) $($_.TimeCreated)"; $_.Message } | Out-Host
    Show-CrashDumps $Out | Out-Host
    Write-Host '==== 应用日志 ===='
    Read-AppLog | Out-Host
    throw
}
finally {
    $editor.Close()
    [SyncInput]::Animate($false)
    $shell.UndoMinimizeALL()
    if ($null -ne $script:peerProcess -and -not $script:peerProcess.HasExited) { $script:peerProcess.Kill() }
    Stop-App
    Remove-Item (Join-Path $Data 'Sync') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path (Join-Path $Data 'database.sqlite3')) { Set-Setting 'language' 'system'; Set-Setting 'quickActions' '[]' }
}
