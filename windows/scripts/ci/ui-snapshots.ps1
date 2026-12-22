# 在 GitHub Actions 的 Windows runner 上实际操作一遍安装好的 PastePlus，并截屏留证：
# 历史面板（含模拟钉钉复制的图片）、截图选区与工具条、录屏设置、倒计时 / 录制中、晾衣架形态。
# 本机没有 Windows 环境，这是改界面后唯一能看到真实效果的办法。截图作为 Actions 产物上传，不进仓库。
# 改了本脚本推到开发分支会自动用最近一次成功的打包重跑（windows-ui-snapshots.yml）。
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Data,
    [Parameter(Mandatory)] [string] $Out
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Input {
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    public static void Chord(params byte[] keys) {
        foreach (var key in keys) keybd_event(key, 0, 0, UIntPtr.Zero);
        Array.Reverse(keys);
        foreach (var key in keys) keybd_event(key, 0, 2, UIntPtr.Zero);
    }
    // 每个键按住一小段时间，接近真人按键（Win+V 由键盘钩子接管，瞬间松开会测不准）。
    public static void SlowChord(params byte[] keys) {
        foreach (var key in keys) { keybd_event(key, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(80); }
        Array.Reverse(keys);
        foreach (var key in keys) { keybd_event(key, 0, 2, UIntPtr.Zero); System.Threading.Thread.Sleep(80); }
    }
    public static void Drag(int x1, int y1, int x2, int y2) {
        SetCursorPos(x1, y1); System.Threading.Thread.Sleep(100);
        mouse_event(2, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(100);
        for (var step = 1; step <= 20; step++) { SetCursorPos(x1 + (x2 - x1) * step / 20, y1 + (y2 - y1) * step / 20); mouse_event(1, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(15); }
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr window);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr window, IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr target, int x, int y, int width, int height, IntPtr source, int sx, int sy, uint op);
    // SRCCOPY | CAPTUREBLT：分层 / 透明窗口也要截进来。位图在 PowerShell 里建，这里只拷像素，避免引用 System.Drawing。
    public static void Blit(IntPtr target, int width, int height) {
        var screen = GetDC(IntPtr.Zero);
        BitBlt(target, 0, 0, width, height, screen, 0, 0, 0x40CC0020);
        ReleaseDC(IntPtr.Zero, screen);
    }
    public static void Wheel(int delta) { mouse_event(0x0800, 0, 0, unchecked((uint)delta), UIntPtr.Zero); }
    public static void Move(int x, int y) { SetCursorPos(x, y); }
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
    // 悬停：SetCursorPos 和位移为 0 的移动都不算真实输入，界面收不到进入事件；按绝对坐标逐步移过去。
    public static void Hover(int x, int y) {
        int width = GetSystemMetrics(0), height = GetSystemMetrics(1);
        for (var step = 12; step >= 0; step--) {
            mouse_event(0x8001, ((x - step * 2) * 65536 + 32768) / width, ((y + step * 2) * 65536 + 32768) / height, 0, UIntPtr.Zero);
            System.Threading.Thread.Sleep(25);
        }
    }
    public static void Click(int x, int y) {
        SetCursorPos(x, y); System.Threading.Thread.Sleep(80);
        mouse_event(2, 0, 0, 0, UIntPtr.Zero); mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string windowClass, string title);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    // 等某个标题的顶层窗口出现（例如保存对话框），出现后切到前台；超时返回 false。
    public static bool WaitForAnyWindow(string[] titles, int timeoutMs) {
        var deadline = Environment.TickCount64 + timeoutMs;
        while (Environment.TickCount64 < deadline) {
            foreach (var title in titles) {
                var window = FindWindow(null, title);
                if (window != IntPtr.Zero) { SetForegroundWindow(window); System.Threading.Thread.Sleep(500); return true; }
            }
            System.Threading.Thread.Sleep(200);
        }
        return false;
    }
}
'@

$ctrl = 0x11; $alt = 0x12; $esc = 0x1B; $enter = 0x0D
function Snap([string] $name) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $hdc = $graphics.GetHdc()
    [Input]::Blit($hdc, $bounds.Width, $bounds.Height)
    $graphics.ReleaseHdc($hdc); $graphics.Dispose()
    $bitmap.Save((Join-Path $Out "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
    Write-Host "snapshot $name"
}
function Step([string] $name, [scriptblock] $action) {
    try { & $action } catch { Write-Host "::warning::$name 失败：$_" }
}

# 1. 一张彩色棋盘格背景铺满屏幕，透明区域透出的应该是它。
$backdrop = @'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$form = New-Object System.Windows.Forms.Form
$form.FormBorderStyle = 'None'; $form.WindowState = 'Maximized'; $form.Text = 'Backdrop'
$form.Add_Paint({ param($s, $e)
  for ($x = 0; $x -lt 2000; $x += 64) { for ($y = 0; $y -lt 1400; $y += 64) {
    $color = if ((($x + $y) / 64) % 2 -eq 0) { [System.Drawing.Color]::FromArgb(255, 70, 140, 220) } else { [System.Drawing.Color]::FromArgb(255, 250, 200, 80) }
    $e.Graphics.FillRectangle((New-Object System.Drawing.SolidBrush $color), $x, $y, 64, 64) } }
  $e.Graphics.DrawString('BACKDROP — transparent areas should show this', (New-Object System.Drawing.Font 'Segoe UI', 20), [System.Drawing.Brushes]::Black, 40, 300)
})
[System.Windows.Forms.Application]::Run($form)
'@
$backdropScript = Join-Path $Out 'backdrop.ps1'
Set-Content $backdropScript $backdrop -Encoding UTF8
Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $backdropScript
Start-Sleep -Seconds 3

# 录屏浮条、倒计时、选区框平时不让截屏截到，这里让它们可见，才能检查外观。
$env:PASTEPLUS_CAPTURE_VISIBLE = '1'
# 界面线程卡顿检测：超过 1 秒没响应就写进日志，便于和截图对照。
$env:PASTEPLUS_WATCHDOG = '1'
Start-Process $Exe
Start-Sleep -Seconds 8
Snap '00-desktop'

# 2. 剪贴板：一段文字；模拟钉钉复制图片（缓存文件路径 + 位图）；模拟资源管理器复制文件（只有路径）。
Step 'clipboard' {
    [System.Windows.Forms.Clipboard]::SetText('PastePlus UI check 文本')
    Start-Sleep -Milliseconds 1200
    $png = Join-Path ([IO.Path]::GetTempPath()) 'DingTalk-check.png'
    $bitmap = New-Object System.Drawing.Bitmap 240, 160
    $g = [System.Drawing.Graphics]::FromImage($bitmap); $g.Clear([System.Drawing.Color]::MediumSeaGreen); $g.DrawString('图片', (New-Object System.Drawing.Font 'Segoe UI', 28), [System.Drawing.Brushes]::White, 60, 50); $g.Dispose()
    $bitmap.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
    $object = New-Object System.Windows.Forms.DataObject
    $object.SetImage($bitmap)
    $files = New-Object System.Collections.Specialized.StringCollection; [void]$files.Add($png)
    $object.SetFileDropList($files)
    [System.Windows.Forms.Clipboard]::SetDataObject($object, $true)
    Start-Sleep -Milliseconds 1500
    $doc = Join-Path $env:USERPROFILE 'Documents\PastePlus-check.docx'; Set-Content $doc 'x'
    $only = New-Object System.Collections.Specialized.StringCollection; [void]$only.Add($doc)
    [System.Windows.Forms.Clipboard]::SetFileDropList($only)
    Start-Sleep -Milliseconds 1500
}

# 3. 历史面板（卡片栏）。runner 上快捷键呼出的面板拿不到前台会立刻收起，再启动一次（单实例唤起）稳定打开。
Step 'history' {
    [Input]::Chord($ctrl, $alt, 0x56); Start-Sleep -Seconds 2
    Snap '01-history-hotkey'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
    Start-Process $Exe; Start-Sleep -Seconds 3
    Snap '01-history-cards'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}

# 3a. 设置：录屏、快捷键、通用、面板、关于与支持（更新开关）五页，用 --settings 直接打开。
Step 'settings' {
    foreach ($page in @(@('录屏', '01d-settings-recording'), @('快捷键', '01e-settings-hotkeys'), @('通用', '01f-settings-general'), @('面板', '01g-settings-panels'), @('关于与支持', '01h-settings-support'))) {
        Start-Process $Exe -ArgumentList '--settings', $page[0]; Start-Sleep -Seconds 3
        Snap $page[1]
    }
    [Input]::Chord($alt, 0x73); Start-Sleep -Seconds 1   # Alt+F4 关掉设置窗口
}

# 3b. 待办和拼图（全局快捷键 Ctrl+Alt+T / Ctrl+Alt+P）。
Step 'todo' {
    [Input]::Chord($ctrl, $alt, 0x54); Start-Sleep -Seconds 3
    Snap '01b-todo'
    [Input]::Chord($ctrl, 0x4E); Start-Sleep -Seconds 2   # Ctrl+N 新建
    Snap '01b-todo-editor'
    [System.Windows.Forms.SendKeys]::SendWait('Check the Windows UI{ENTER}'); Start-Sleep -Seconds 2
    Snap '01b-todo-created'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}
Step 'collage' {
    [Input]::Chord($ctrl, $alt, 0x50); Start-Sleep -Seconds 3
    Snap '01c-collage'
    [Input]::Chord($alt, 0x73); Start-Sleep -Seconds 1   # Alt+F4 关掉拼图窗口
}

# 4. 截图：框选、工具条、录屏设置、倒计时、录制中、保存。
Step 'capture' {
    [Input]::Chord($ctrl, $alt, 0x53); Start-Sleep -Seconds 3
    Snap '02-capture-select'
    [Input]::Drag(150, 100, 650, 400); Start-Sleep -Seconds 2
    Snap '03-capture-annotate'
    [Input]::Drag(250, 200, 450, 300); Start-Sleep -Seconds 1   # 画一个箭头（默认工具）
    Snap '03b-capture-arrow'
    # 用截图面板快捷键打开录屏选项：按钮坐标随工具条布局变化，点击曾长期落空。
    [Input]::Chord($ctrl, 0x52); Start-Sleep -Seconds 2   # Ctrl+R
    Snap '04-record-settings'
    [Input]::Chord($enter); Start-Sleep -Milliseconds 1500
    Snap '05-record-countdown'
    Start-Sleep -Seconds 3
    Snap '06-recording'
    Start-Sleep -Seconds 5
    # 默认录 30 秒才自动结束。慢的 runner 上录制结束和保存框都会晚一些：等保存框出现再输入路径，否则按键落空、录屏没存下来（2026-11-19 main 构建出现过）。
    if (-not [Input]::WaitForAnyWindow(@('保存录屏', 'Save Recording'), 50000)) { Write-Host '::warning::50 秒内没有出现「保存录屏 / Save Recording」对话框' }
    Snap '07-record-save'
    $target = Join-Path $Out 'recording.mp4'
    [System.Windows.Forms.SendKeys]::SendWait($target)
    Start-Sleep -Milliseconds 500
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Start-Sleep -Seconds 15
    Snap '08-record-done'
    if (Test-Path $target) {
        $shell = New-Object -ComObject Shell.Application
        $item = $shell.Namespace((Split-Path $target)).ParseName((Split-Path $target -Leaf))
        Write-Host "recording.mp4 $((Get-Item $target).Length) bytes, duration $($item.ExtendedProperty('System.Media.Duration') / 1e7) s, $($item.ExtendedProperty('System.Video.FrameWidth'))x$($item.ExtendedProperty('System.Video.FrameHeight'))"
    } else { Write-Host '::warning::没有生成 recording.mp4' }
}

# 4b. 钉图缩放：放大、缩小时钉图中心应保持不动（用户反馈 0.9.5 缩放抖动很大）。
Step 'pin' {
    [Input]::Chord($ctrl, $alt, 0x53); Start-Sleep -Seconds 3
    [Input]::Drag(300, 200, 600, 400); Start-Sleep -Seconds 2
    [Input]::Chord($ctrl, 0x50); Start-Sleep -Seconds 2      # Ctrl+P 钉到屏幕
    Snap '12-pin'
    [Input]::Move(600, 400); Start-Sleep -Milliseconds 300
    for ($step = 0; $step -lt 3; $step++) { [Input]::Wheel(120); Start-Sleep -Milliseconds 120 }
    Start-Sleep -Seconds 1
    Snap '12b-pin-zoom-in'
    for ($step = 0; $step -lt 24; $step++) { [Input]::Wheel(-20); Start-Sleep -Milliseconds 8 }   # 模拟触控板的连续小步
    Start-Sleep -Seconds 1
    Snap '12c-pin-zoom-out'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}

# 4b2. AI 助手：用假的 claude（npm 生成的那种 .cmd 外壳 + node 脚本）代替真实模型，不联网、不需要账号。
#      放进用户 PATH 后不重启 PastePlus，顺带验证能找到刚装好的命令行工具、外壳能还原成 node、提示词和截图能送到。
Step 'ai-assistant' {
    $fake = Join-Path ([IO.Path]::GetTempPath()) 'fake cli 中文'
    New-Item -ItemType Directory -Force (Join-Path $fake 'node_modules\fake') | Out-Null
    Set-Content (Join-Path $fake 'claude.cmd') -Encoding ASCII @'
@ECHO off
GOTO start
:find_dp0
SET dp0=%~dp0
EXIT /b
:start
SETLOCAL
CALL :find_dp0
SET "_prog=node"
endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & "%_prog%"  "%dp0%\node_modules\fake\cli.js" %*
'@
    Set-Content (Join-Path $fake 'node_modules\fake\cli.js') -Encoding UTF8 @'
const fs = require('fs'), path = require('path');
const prompt = fs.readFileSync(0, 'utf8'), args = process.argv.slice(2);
const dir = args[args.indexOf('--add-dir') + 1] || '';
const image = args.includes('--add-dir') && fs.existsSync(path.join(dir, 'capture.png')) ? fs.statSync(path.join(dir, 'capture.png')).size : 0;
fs.writeFileSync(path.join(__dirname, 'call.json'), JSON.stringify({ args, promptLength: prompt.length, hasRequest: prompt.includes('Current User Request'), image }));
const send = value => console.log(JSON.stringify(value));
send({ type: 'system', subtype: 'init' });
setTimeout(() => {
  const reply = { message: '已圈出重点，并给一处内容打码。', actions: [
    { tool: 'add_ellipse', arguments: { rect: [0.1, 0.15, 0.35, 0.3] } },
    { tool: 'add_mosaic', arguments: { rect: [0.55, 0.2, 0.3, 0.15] } },
    { tool: 'add_text_callout', arguments: { text: '看这里', x: 0.12, y: 0.55 } },
    { tool: 'add_step_stamp', arguments: { number: 1, x: 0.8, y: 0.7 } } ] };
  send({ type: 'result', is_error: false, result: JSON.stringify(reply) });
}, 6000);
'@
    $path = [Environment]::GetEnvironmentVariable('Path', 'User')
    [Environment]::SetEnvironmentVariable('Path', "$fake;$path", 'User')
    [Input]::Chord($ctrl, $alt, 0x53); Start-Sleep -Seconds 3
    [Input]::Drag(200, 120, 800, 420); Start-Sleep -Seconds 2
    [Input]::Hover(764, 477); Start-Sleep -Seconds 1           # 悬停 ✦ 按钮（1024×768、这个选区下的位置）
    Snap '15-ai-bubble'
    [Input]::Hover(100, 700); Start-Sleep -Milliseconds 800
    [Input]::Chord($ctrl, 0x4B); Start-Sleep -Seconds 4       # Ctrl+K 打开助手
    Snap '15-ai-dock'
    [System.Windows.Forms.SendKeys]::SendWait('circle the key points{ENTER}'); Start-Sleep -Seconds 3
    Snap '15b-ai-running'
    [Input]::Chord($esc); Start-Sleep -Seconds 1               # 收起面板，处理继续，左上角显示进度
    Snap '15c-ai-badge'
    Start-Sleep -Seconds 12
    Snap '15d-ai-result'
    [Input]::Chord($ctrl, 0x4B); Start-Sleep -Seconds 2
    Snap '15e-ai-conversation'
    [Input]::Chord($esc); Start-Sleep -Milliseconds 500
    [Input]::Chord($ctrl, 0x5A); Start-Sleep -Seconds 1        # 一次撤销应去掉全部 AI 标注
    Snap '15f-ai-undone'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
    $call = Join-Path $fake 'node_modules\fake\call.json'
    if (Test-Path -LiteralPath $call) {
        $received = Get-Content -LiteralPath $call -Raw; Write-Host "check ai-cli $received"
        $parsed = $received | ConvertFrom-Json
        if (-not $parsed.hasRequest -or $parsed.image -le 0) { Write-Host '::warning::假 CLI 没有收到完整的提示词或截图' }
    } else { Write-Host '::warning::AI 助手没有调用到假 CLI' }
    Start-Process $Exe -ArgumentList '--settings', 'AI'; Start-Sleep -Seconds 4
    Snap '15g-settings-agents'
    [Input]::Move(610, 450)
    for ($step = 0; $step -lt 12; $step++) { [Input]::Wheel(-120); Start-Sleep -Milliseconds 60 }
    Start-Sleep -Seconds 1
    Snap '15h-settings-agents-bottom'
    [Input]::Click(610, 559); Start-Sleep -Seconds 1          # 页面底部的「高级设置」
    [Input]::Move(610, 450)
    for ($step = 0; $step -lt 12; $step++) { [Input]::Wheel(-120); Start-Sleep -Milliseconds 60 }
    Start-Sleep -Seconds 1
    Snap '15i-settings-agents-advanced'
    [Input]::Chord($alt, 0x73); Start-Sleep -Seconds 1
    [Environment]::SetEnvironmentVariable('Path', $path, 'User')
}

# 4c. 内存：连续截图 12 次（框选 → 回车复制），每次记录 PastePlus 的私有内存和工作集。
#     用户反馈多次截图后内存涨到 400MB 不回落；截图窗口关闭后内存应回到接近初始值。
Step 'memory' {
    function Memory([string] $label) {
        $process = Get-Process PastePlus -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($process) {
            $process.Refresh()
            Write-Host ("memory {0,-10} private {1,6:N1} MB  working set {2,6:N1} MB" -f $label, ($process.PrivateMemorySize64 / 1MB), ($process.WorkingSet64 / 1MB))
        }
    }
    Memory 'start'
    for ($round = 1; $round -le 12; $round++) {
        [Input]::Chord($ctrl, $alt, 0x53); Start-Sleep -Seconds 2
        [Input]::Drag(200, 150, 700, 450); Start-Sleep -Milliseconds 800
        [Input]::Chord($enter); Start-Sleep -Seconds 2
        Memory "capture$round"
    }
    Start-Sleep -Seconds 10
    Memory 'idle10s'
}

# 5. 晾衣架、跟随光标：改设置后重启。
function Use-PanelStyle([string] $style) {
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    $db = Join-Path $Data 'database.sqlite3'
    python -I -c @"
import json, sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
row = db.execute('SELECT payload FROM settings WHERE id = 1').fetchone()
data = json.loads(row[0]) if row else {}
data['historyPanelStyle'] = sys.argv[2]
data['lastHistoryTab'] = 'all'
db.execute('INSERT OR REPLACE INTO settings(id, payload, updated_at) VALUES(1, ?, ?)', (json.dumps(data).encode(), time.time()))
db.commit()
"@ $db $style
    Start-Process $Exe; Start-Sleep -Seconds 8
}
# 晾衣架：背景必须透明，透出后面的棋盘格（0.9.3 用户反馈底色不透明、阴影被截断）。
Step 'clothesline' {
    Use-PanelStyle 'clothesline'
    # 已在运行时再启动一次会让它打开历史面板（刚启动时全局快捷键拿不到前台，面板会立刻收起）。
    Start-Process $Exe; Start-Sleep -Seconds 3
    Snap '09-clothesline'
    [Input]::Hover(512, 455)
    Start-Sleep -Seconds 2
    Snap '10-clothesline-toolbar'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}
Step 'cursor' {
    Use-PanelStyle 'cursor'
    [System.Windows.Forms.Cursor]::Position = New-Object System.Drawing.Point 300, 300
    [Input]::Chord($ctrl, $alt, 0x56); Start-Sleep -Seconds 3
    [Input]::Chord($esc); Start-Sleep -Seconds 1
    Start-Process $Exe; Start-Sleep -Seconds 3
    Snap '11-cursor-panel'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}

# 6. Win+V 开关与 Print Screen 单键：开着时由 PastePlus 响应，重启程序后仍有效，关掉后不再响应。
function Set-Settings([hashtable] $values) {
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    $json = Join-Path ([IO.Path]::GetTempPath()) 'pasteplus-settings.json'
    [IO.File]::WriteAllText($json, ($values | ConvertTo-Json -Depth 5))
    python -I -c @"
import json, sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
row = db.execute('SELECT payload FROM settings WHERE id = 1').fetchone()
data = json.loads(row[0]) if row else {}
data.update(json.load(open(sys.argv[2], encoding='utf-8-sig')))
db.execute('INSERT OR REPLACE INTO settings(id, payload, updated_at) VALUES(1, ?, ?)', (json.dumps(data).encode(), time.time()))
db.commit()
"@ (Join-Path $Data 'database.sqlite3') $json
    Start-Process $Exe; Start-Sleep -Seconds 8
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}
function Count-HistoryHotKey {
    $text = Get-ChildItem (Join-Path $Data 'Logs') -Filter 'pasteplus-*.log' | ForEach-Object {
        $stream = [IO.File]::Open($_.FullName, 'Open', 'Read', 'ReadWrite'); $reader = New-Object IO.StreamReader $stream
        $reader.ReadToEnd(); $reader.Dispose()
    }
    return ([regex]::Matches(($text -join "`n"), '历史快捷键：')).Count
}
function Test-WinV([int] $expected, [string] $name) {
    $before = Count-HistoryHotKey
    [Input]::SlowChord(0x5B, 0x56); Start-Sleep -Seconds 3
    Snap $name
    $opened = (Count-HistoryHotKey) - $before
    if ($opened -eq $expected) { Write-Host "check $name ok（触发 $opened 次）" }
    else { Write-Host "::warning::$name 不符合预期：应触发 $expected 次，实际 $opened 次" }
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}
Step 'win-v' {
    # Windows 11 默认把 Print Screen 交给系统截图工具：先关掉再重启资源管理器，等同用户在系统设置里关闭。
    Set-ItemProperty 'HKCU:\Control Panel\Keyboard' PrintScreenKeyForSnippingEnabled 0 -Type DWord
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 5
    Set-Settings @{ historyPanelStyle = 'cards'; windowsTakeOverWinV = $true; screenshotHotKey = @{ keyCode = 0x2C; modifierFlags = 0 } }
    Test-WinV 1 '13-winv-on'
    [Input]::SlowChord(0x2C); Start-Sleep -Seconds 3
    Snap '13b-print-screen'
    [Input]::Chord($esc); Start-Sleep -Seconds 2
    Set-Settings @{ windowsTakeOverWinV = $true }
    Test-WinV 1 '13c-winv-restarted'
    Set-Settings @{ windowsTakeOverWinV = $false }
    Test-WinV 0 '13d-winv-off'
}

# 7. 数据目录带中文、空格和百分号时图片缩略图仍要显示（GitHub #19），走设置里「更换数据位置」的迁移流程。
#    放在最后：之后日志也在新目录。
Step 'non-ascii-data' {
    $moved = Join-Path $env:RUNNER_TEMP '数据 目录 100%'
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    Set-ItemProperty 'HKCU:\Software\PastePlus' PendingDataDirectory $moved
    Start-Process $Exe; Start-Sleep -Seconds 10
    if (-not (Test-Path -LiteralPath (Join-Path $moved 'database.sqlite3'))) { throw '数据没有迁移到中文目录' }
    $script:Data = $moved
    [Input]::Chord($esc); Start-Sleep -Seconds 1
    Start-Process $Exe; Start-Sleep -Seconds 3
    Snap '14-non-ascii-thumbnails'
    [Input]::Chord($esc); Start-Sleep -Seconds 1
}

$logs = Get-ChildItem (Join-Path $Data 'Logs') -Filter 'pasteplus-*.log' -ErrorAction SilentlyContinue | Get-Content -Raw
$logs
Set-Content (Join-Path $Out 'pasteplus.log') $logs
Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
