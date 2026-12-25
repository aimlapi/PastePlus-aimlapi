# 仅用于 CI 的临时数据目录：在卡片栏、晾衣架、跟随光标三种历史面板里反复收藏 / 取消收藏
# （面板内快捷键、右键菜单「收藏」、先悬停「收藏到 ›」子菜单再点「收藏」、新建收藏夹后再收藏），
# 每一步检查原进程仍存活、日志没有错误。0.11.0 用户反馈收藏几条记录后卡死退出。
# 进程退出时输出系统事件日志里的崩溃记录（异常代码、出错模块）和应用日志，便于定位。
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Data,
    # 失败时的截图放在这里
    [string] $Out
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/crash-dumps.ps1"
Enable-CrashDumps
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class FavInput {
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    public static void Chord(params byte[] keys) {
        foreach (var key in keys) keybd_event(key, 0, 0, UIntPtr.Zero);
        Array.Reverse(keys);
        foreach (var key in keys) keybd_event(key, 0, 2, UIntPtr.Zero);
    }
    public static void Move(int x, int y) { SetCursorPos(x, y); }
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    public static int ForegroundProcess() { uint process; GetWindowThreadProcessId(GetForegroundWindow(), out process); return (int)process; }
    public static void Click(int x, int y, bool right) {
        SetCursorPos(x, y); System.Threading.Thread.Sleep(80);
        mouse_event(right ? 8u : 2u, 0, 0, 0, UIntPtr.Zero);
        mouse_event(right ? 16u : 4u, 0, 0, 0, UIntPtr.Zero);
    }
}
'@

$ctrl = 0x11; $esc = 0x1B; $right = 0x27; $left = 0x25; $up = 0x26; $down = 0x28; $tab = 0x09; $enter = 0x0D; $keyD = 0x44; $keyG = 0x47
$started = Get-Date
$script:app = $null
$script:step = '启动'
$UIA = [System.Windows.Automation.AutomationElement]

function Show-Diagnostics {
    Write-Host '==== 系统事件日志（崩溃 / 无响应） ===='
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $started } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -in 'Application Error', 'Application Hang', 'Windows Error Reporting', '.NET Runtime' } |
        ForEach-Object { "---- $($_.ProviderName) #$($_.Id) $($_.TimeCreated)"; $_.Message }
    Show-CrashDumps $Out
    Write-Host '==== 应用日志 ===='
    Get-ChildItem (Join-Path $Data 'Logs') -Filter 'pasteplus-*.log' -ErrorAction SilentlyContinue | Get-Content -Raw
}

# 失败时屏幕上是什么样、界面自动化里看得到什么。
function Show-Screen {
    if ($null -eq $script:app -or $script:app.HasExited) { return }
    if ($Out) {
        New-Item -ItemType Directory -Force $Out | Out-Null
        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        $graphics.Dispose()
        $bitmap.Save((Join-Path $Out '98-favorites-failed.png'), [System.Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
    }
    $byProcess = New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $script:app.Id)
    foreach ($window in $UIA::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $byProcess)) {
        Write-Host "窗口「$($window.Current.Name)」$($window.Current.BoundingRectangle)"
        $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | Select-Object -First 60 |
            ForEach-Object { try { Write-Host "  $($_.Current.ControlType.ProgrammaticName) 「$($_.Current.Name)」 $($_.Current.BoundingRectangle)" } catch { } }
    }
}

function Assert-Alive {
    $script:app.Refresh()
    if ($script:app.HasExited) {
        Show-Diagnostics
        throw "「$($script:step)」后 PastePlus 退出，退出代码 $($script:app.ExitCode)"
    }
    if (-not $script:app.Responding) {
        Start-Sleep -Seconds 5
        $script:app.Refresh()
        if (-not $script:app.HasExited -and -not $script:app.Responding) {
            Show-Diagnostics
            throw "「$($script:step)」后 PastePlus 界面线程无响应"
        }
        Assert-Alive
    }
}

function Use-PanelStyle([string] $style) {
    # 刚静默安装完的数据库可能还没建表：先正常启动一次，让应用建好库和设置。
    if (-not (Get-Process PastePlus -ErrorAction SilentlyContinue)) {
        Start-Process $Exe
        Start-Sleep -Seconds 8
    }
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    python -I -c @"
import json, sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
db.execute('CREATE TABLE IF NOT EXISTS settings (id INTEGER PRIMARY KEY CHECK (id = 1), payload BLOB NOT NULL, updated_at REAL NOT NULL)')
row = db.execute('SELECT payload FROM settings WHERE id = 1').fetchone()
data = json.loads(row[0]) if row else {}
data['historyPanelStyle'] = sys.argv[2]
data['autoHidePanels'] = False
data['lastHistoryTab'] = 'all'
db.execute('INSERT OR REPLACE INTO settings(id, payload, updated_at) VALUES(1, ?, ?)', (json.dumps(data).encode(), time.time()))
db.commit()
"@ (Join-Path $Data 'database.sqlite3') $style
    if ($LASTEXITCODE -ne 0) { throw "无法切换历史面板形态 $style" }
    $script:app = Start-Process $Exe -PassThru
    Start-Sleep -Seconds 6
}

function Open-Panel {
    # 已在运行时再启动一次会打开历史面板（runner 上全局快捷键呼出的面板拿不到前台）。
    Start-Process $Exe
    Start-Sleep -Seconds 2
    Assert-Alive
    if ([FavInput]::ForegroundProcess() -ne $script:app.Id) { Write-Host '::warning::历史面板没有拿到前台，按键可能没送达' }
}

# 在 PastePlus 的所有顶层窗口（含右键菜单的弹出窗口）里找名称匹配的界面元素。
function Find-Element(
    [string] $pattern,
    [int] $timeoutMs = 3000,
    [int] $minWidth = 60,
    [switch] $RequireInsideWindow,
    [switch] $Quiet
) {
    $deadline = (Get-Date).AddMilliseconds($timeoutMs)
    $byProcess = New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $script:app.Id)
    $screen = [System.Windows.Forms.SystemInformation]::VirtualScreen
    do {
        $windows = $UIA::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $byProcess)
        foreach ($window in $windows) {
            $winRect = $window.Current.BoundingRectangle
            if ($window.Current.Name -match $pattern) { return $window }
            foreach ($element in $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
                try {
                    if ($element.Current.Name -match $pattern) {
                        if ($element.Current.IsOffscreen) { continue }
                        # 缓存里不在界面上的卡片也会被找到，没有有效位置，跳过。
                        $rect = $element.Current.BoundingRectangle
                        if ([double]::IsNaN($rect.Width) -or $rect.Width -lt $minWidth -or $rect.Height -le 0) { continue }
                        $cx = $rect.X + $rect.Width / 2
                        $cy = $rect.Y + $rect.Height / 2
                        if ($cx -lt $screen.Left -or $cx -gt $screen.Right -or $cy -lt $screen.Top -or $cy -gt $screen.Bottom) { continue }
                        if ($RequireInsideWindow -and -not [double]::IsNaN($winRect.Width) -and $winRect.Width -gt 40) {
                            $inset = [Math]::Min(12, $rect.Width / 4)
                            if ($rect.X + $inset -lt $winRect.X -or $rect.X + $rect.Width - $inset -gt $winRect.X + $winRect.Width) { continue }
                            if ($cy -lt $winRect.Y -or $cy -gt $winRect.Y + $winRect.Height) { continue }
                        }
                        return $element
                    }
                } catch { }
            }
        }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    if (-not $Quiet -and -not $script:dumped) {
        # 只输出一次：找不到时看看界面自动化里到底有哪些元素。
        $script:dumped = $true
        foreach ($window in $windows) {
            Write-Host "窗口「$($window.Current.Name)」$($window.Current.BoundingRectangle)"
            $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
                Select-Object -First 60 | ForEach-Object { try { Write-Host "  $($_.Current.ControlType.ProgrammaticName) 「$($_.Current.Name)」 $($_.Current.BoundingRectangle)" } catch { } }
        }
    }
    return $null
}

function Find-MenuItem([string] $pattern, [int] $timeoutMs = 2000) {
    $deadline = (Get-Date).AddMilliseconds($timeoutMs)
    $byProcess = New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $script:app.Id)
    $menuCond = New-Object System.Windows.Automation.PropertyCondition($UIA::ControlTypeProperty, [System.Windows.Automation.ControlType]::MenuItem)
    do {
        $windows = $UIA::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $byProcess)
        foreach ($window in $windows) {
            foreach ($element in $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $menuCond)) {
                try {
                    if ($element.Current.IsOffscreen) { continue }
                    if ($element.Current.Name -match $pattern) {
                        $rect = $element.Current.BoundingRectangle
                        if (-not [double]::IsNaN($rect.Width) -and $rect.Width -gt 0 -and $rect.Height -gt 0) { return $element }
                    }
                } catch { }
            }
        }
        Start-Sleep -Milliseconds 120
    } while ((Get-Date) -lt $deadline)
    return $null
}

function Center($element) {
    $rect = $element.Current.BoundingRectangle
    return @([int]($rect.X + $rect.Width / 2), [int]($rect.Y + $rect.Height / 2))
}

function Step([string] $name, [scriptblock] $action) {
    $script:step = $name
    & $action
    Start-Sleep -Milliseconds 500
    Assert-Alive
}

function Assert-NoGroupEditor([string] $context) {
    $editor = Find-Element '^(新建|编辑)收藏夹$|^(New|Edit) Folder$' -TimeoutMs 250 -MinWidth 60 -Quiet
    if ($null -ne $editor) {
        [FavInput]::Chord($esc)
        Start-Sleep -Milliseconds 300
        throw "「$context」意外打开或残留了收藏夹编辑框"
    }
}

function Ensure-ToolbarExpanded([string] $style) {
    if ($style -ne 'clothesline') { return }
    $existing = Find-Element '^收藏到收藏夹$|^Add to Folder$' -TimeoutMs 300 -MinWidth 16 -Quiet
    if ($null -ne $existing) { return }
    $collapsed = Find-Element '^展开历史面板工具栏$|^Expand History Toolbar$' -TimeoutMs 1500 -MinWidth 16
    if ($null -eq $collapsed) { throw '晾衣架工具栏未找到展开按钮' }
    $cx, $cy = Center $collapsed
    [FavInput]::Click($cx, $cy, $false)
    Start-Sleep -Milliseconds 350
    Assert-Alive
}

function Click-ToolbarAddToFolder([string] $style, [string] $expectedFolderPattern) {
    Ensure-ToolbarExpanded $style
    $btn = Find-Element '^收藏到收藏夹$|^Add to Folder$' -TimeoutMs 3000 -MinWidth 16
    if ($null -eq $btn) { throw '未找到工具栏「收藏到收藏夹」按钮' }
    $bx, $by = Center $btn
    [FavInput]::Click($bx, $by, $false)
    Start-Sleep -Milliseconds 600
    Assert-Alive
    $newFolderItem = Find-MenuItem '新建收藏夹|New Folder' -TimeoutMs 1500
    if ($null -eq $newFolderItem) { throw '点击工具栏「收藏到收藏夹」后未弹出菜单' }
    if ($expectedFolderPattern) {
        $folderItem = Find-MenuItem $expectedFolderPattern -TimeoutMs 1000
        if ($null -eq $folderItem) { throw "「收藏到收藏夹」菜单里未找到收藏夹（$expectedFolderPattern）" }
    }
    [FavInput]::Chord($esc)
    Start-Sleep -Milliseconds 350
    Assert-Alive
    Assert-NoGroupEditor "$style 工具栏收藏到收藏夹"
}

function Test-MultiSelectAddToFolder([string] $style) {
    Ensure-ToolbarExpanded $style
    $multiBtn = Find-Element '^多选$|^Multi-Select$' -TimeoutMs 3000 -MinWidth 16
    if ($null -eq $multiBtn) { throw '未找到工具栏「多选」按钮' }
    $mx, $my = Center $multiBtn
    [FavInput]::Click($mx, $my, $false)
    Start-Sleep -Milliseconds 500
    Assert-Alive

    $addBtn = Find-Element '^收藏到$|^To Folder$|^Add to Folder$' -TimeoutMs 3000 -MinWidth 30
    if ($null -eq $addBtn) { throw '进入多选后未找到「收藏到」按钮' }
    $ax, $ay = Center $addBtn
    [FavInput]::Click($ax, $ay, $false)
    Start-Sleep -Milliseconds 600
    Assert-Alive

    $newFolderItem = Find-MenuItem '新建收藏夹|New Folder' -TimeoutMs 1500
    if ($null -eq $newFolderItem) { throw '多选点击「收藏到」后未弹出菜单' }
    [FavInput]::Chord($esc)
    Start-Sleep -Milliseconds 350
    Assert-Alive

    $doneBtn = Find-Element '^完成$|^Done$' -TimeoutMs 2000 -MinWidth 30
    if ($null -ne $doneBtn) {
        $dx, $dy = Center $doneBtn
        [FavInput]::Click($dx, $dy, $false)
    } else {
        [FavInput]::Chord($esc)
    }
    Start-Sleep -Milliseconds 400
    Assert-Alive
    # 还在多选时右键卡片不会弹出收藏菜单，先确认真的退出了。
    $doneBtn = Find-Element '^完成$|^Done$' -TimeoutMs 300 -MinWidth 30 -Quiet
    if ($null -ne $doneBtn) {
        Write-Host '::warning::点了「完成」还在多选里，再点一次'
        if ($Out) { Show-Screen }
        $dx, $dy = Center $doneBtn
        [FavInput]::Click($dx, $dy, $false)
        Start-Sleep -Milliseconds 400
        if ($null -ne (Find-Element '^完成$|^Done$' -TimeoutMs 300 -MinWidth 30 -Quiet)) { throw '点「完成」没有退出多选' }
    }
    Assert-NoGroupEditor "$style 多选收藏到"
}

# 右键记录 →（可选打开「收藏到 ›」子菜单）→ 直接定位并点击「收藏 / 取消收藏」菜单项。
function Favorite-ViaMenu([string] $pattern, [bool] $openSubmenu, [string] $style = 'cards') {
    Assert-NoGroupEditor '右键收藏前'
    $target = Find-Element $pattern -TimeoutMs 3000 -MinWidth 60 -RequireInsideWindow
    if ($null -eq $target) {
        # 如果卡片刚好滚出可视区域，尝试回滚一次再找（cursor 为竖向列表，用 Up；其余用 Left）
        $backKey = if ($style -eq 'cursor') { $up } else { $left }
        for ($i = 0; $i -lt 4; $i++) { [FavInput]::Chord($backKey); Start-Sleep -Milliseconds 120 }
        $target = Find-Element $pattern -TimeoutMs 2000 -MinWidth 60 -RequireInsideWindow
    }
    if ($null -eq $target) { throw "没找到窗口内可见的记录卡片（$pattern）" }
    Write-Host "右键「$($target.Current.Name)」"
    $x, $y = Center $target
    [FavInput]::Click($x, $y, $true)
    $favItem = Find-MenuItem '^(取消)?收藏(（.*）)?$|^(Un)?Star( \(.*\))?$' -TimeoutMs 1500
    if ($null -eq $favItem) {
        # 偶发首次右键未聚焦到面板时再重试一次
        [FavInput]::Click($x, $y, $true)
        $favItem = Find-MenuItem '^(取消)?收藏(（.*）)?$|^(Un)?Star( \(.*\))?$' -TimeoutMs 1500
    }
    if ($null -eq $favItem) { throw '右键卡片后未找到「收藏 / 取消收藏」菜单项' }
    Assert-Alive

    if ($openSubmenu) {
        $subItem = Find-MenuItem '^收藏到$|^Add to Folder$|^To Folder$' -TimeoutMs 1200
        if ($null -eq $subItem) { throw '右键菜单里未找到「收藏到」子菜单' }
        $sx, $sy = Center $subItem
        [FavInput]::Move($sx, $sy)
        Start-Sleep -Milliseconds 600
        if ($null -eq (Find-MenuItem '新建收藏夹|New Folder' -TimeoutMs 700)) {
            [FavInput]::Chord($right)
            Start-Sleep -Milliseconds 450
        }
        Assert-Alive
        $favItem = Find-MenuItem '^(取消)?收藏(（.*）)?$|^(Un)?Star( \(.*\))?$' -TimeoutMs 1200
        if ($null -eq $favItem) { throw '展开「收藏到」子菜单后未找到「收藏 / 取消收藏」菜单项' }
    }

    $fx, $fy = Center $favItem
    [FavInput]::Move($fx, $fy)
    Start-Sleep -Milliseconds 250
    [FavInput]::Click($fx, $fy, $false)
    Start-Sleep -Milliseconds 700
    Assert-Alive
    Assert-NoGroupEditor '右键收藏后'
}

function Favorite-ViaHotKey([int] $count, [string] $style = 'cards') {
    $nextKey = if ($style -eq 'cursor') { $down } else { $right }
    for ($index = 0; $index -lt $count; $index++) {
        [FavInput]::Chord($ctrl, $keyD)
        Start-Sleep -Milliseconds 350
        Assert-Alive
        [FavInput]::Chord($nextKey)
        Start-Sleep -Milliseconds 150
    }
}

function Run-Panel([string] $style) {
    Step "$style：打开面板" { Open-Panel }
    if ($style -eq 'cursor') {
        Step "$style：切到文本分类" {
            $textTab = Find-Element '^文本$|^Text$' -TimeoutMs 2000 -MinWidth 16
            if ($null -eq $textTab) { throw '跟随光标面板未找到「文本」分类标签' }
            $tx, $ty = Center $textTab
            [FavInput]::Click($tx, $ty, $false)
            Start-Sleep -Milliseconds 400
            Assert-Alive
        }
    }
    Step "$style：快捷键连续收藏" { Favorite-ViaHotKey 8 $style }
    Step "$style：快捷键取消收藏" {
        $prevKey = if ($style -eq 'cursor') { $up } else { $left }
        for ($index = 0; $index -lt 8; $index++) { [FavInput]::Chord($prevKey); Start-Sleep -Milliseconds 100 }
        Favorite-ViaHotKey 8 $style
    }
    for ($index = 0; $index -lt 6; $index++) {
        Step "$style：右键收藏 $index" { Favorite-ViaMenu '^PastePlus 收藏回归 \d+$' ($index % 2 -eq 0) $style }
    }
    if ($style -ne 'cursor') {
        Step "$style：新建收藏夹前点击工具栏收藏到收藏夹" { Click-ToolbarAddToFolder $style $null }
    }
    Step "$style：新建收藏夹" {
        [FavInput]::Chord($ctrl, $keyG); Start-Sleep -Milliseconds 800
        Assert-Alive
        $editor = Find-Element '^新建收藏夹$|^New Folder$' -TimeoutMs 1500 -MinWidth 60
        if ($null -eq $editor) { throw "$style 按 Ctrl+G 后未打开新建收藏夹浮层" }
        [FavInput]::Chord($enter); Start-Sleep -Milliseconds 800
        Assert-NoGroupEditor "$style 新建收藏夹提交后"
    }
    if ($style -ne 'cursor') {
        Step "$style：新建收藏夹后点击工具栏收藏到收藏夹" { Click-ToolbarAddToFolder $style '^(?!新建收藏夹|New Folder…$).+' }
        Step "$style：进入多选并点击收藏到" { Test-MultiSelectAddToFolder $style }
    }
    for ($index = 0; $index -lt 6; $index++) {
        Step "$style：有收藏夹后右键收藏 $index" { Favorite-ViaMenu '^PastePlus 收藏回归 \d+$' $true $style }
    }
    Step "$style：有收藏夹后快捷键收藏" { Favorite-ViaHotKey 6 $style }
    Step "$style：收藏分类里取消收藏" {
        Ensure-ToolbarExpanded $style
        $favTab = Find-Element '^收藏$|^Favorites$|^Starred$' -TimeoutMs 2000 -MinWidth 16
        if ($null -eq $favTab) { throw "$style 面板未找到「收藏」分类标签" }
        $fx, $fy = Center $favTab
        [FavInput]::Click($fx, $fy, $false)
        Start-Sleep -Milliseconds 400
        Assert-Alive
        Favorite-ViaHotKey 4 $style
    }
    Step "$style：关闭面板" { [FavInput]::Chord($esc); Start-Sleep -Milliseconds 300; [FavInput]::Chord($esc) }
}

try {
    Use-PanelStyle 'cards'
    $script:step = '准备剪贴板记录'
    for ($index = 11; $index -ge 0; $index--) {
        [System.Windows.Forms.Clipboard]::SetText("PastePlus 收藏回归 $index")
        Start-Sleep -Milliseconds 400
    }
    [System.Windows.Forms.Clipboard]::SetText('https://example.com/pasteplus-favorite-regression')
    Start-Sleep -Milliseconds 600
    Assert-Alive

    Run-Panel 'cards'
    Use-PanelStyle 'clothesline'
    Run-Panel 'clothesline'
    Use-PanelStyle 'cursor'
    [System.Windows.Forms.Cursor]::Position = New-Object System.Drawing.Point 300, 300
    Run-Panel 'cursor'

    $logs = Get-ChildItem (Join-Path $Data 'Logs') -Filter 'pasteplus-*.log' | Get-Content -Raw
    if ($logs -match '\[ERROR\]') { Show-Diagnostics; throw '收藏回归期间出现错误' }
    Write-Host '收藏回归通过：三种历史面板里快捷键 / 右键菜单 / 收藏夹收藏与取消收藏后进程仍在运行'
}
catch {
    Write-Host "==== 「$($script:step)」失败：$_ ===="
    Show-Screen
    throw
}
finally {
    if ($null -ne $script:app -and -not $script:app.HasExited) { Stop-Process -Id $script:app.Id -Force }
}
