# 外部 Agent 接口（pasteplus 命令与 MCP）的回归：在真实 Windows 上验证命名管道、标准输入输出、自动启动、截图和中文。
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Data
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding $false
$work = Join-Path ([IO.Path]::GetTempPath()) 'pasteplus 接口 测试'
New-Item -ItemType Directory -Force $work | Out-Null

function Fail([string] $message) { throw "接口回归失败：$message" }
function Assert([bool] $condition, [string] $message) { if (-not $condition) { Fail $message }; Write-Host "ok  $message" }

# 图形子系统的程序直接在 PowerShell 里调用不会等待，这里用重定向的方式运行，与 AI 客户端一致。
function Invoke-Exe([string[]] $arguments, [string] $inputText = $null, [int] $timeoutMs = 60000) {
    $info = New-Object System.Diagnostics.ProcessStartInfo $Exe
    foreach ($argument in $arguments) { $info.ArgumentList.Add($argument) }
    $info.UseShellExecute = $false; $info.WorkingDirectory = $work
    $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $info.StandardInputEncoding = $utf8; $info.StandardOutputEncoding = $utf8; $info.StandardErrorEncoding = $utf8
    $process = [System.Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync(); $errors = $process.StandardError.ReadToEndAsync()
    if ($inputText) { $process.StandardInput.Write($inputText) }
    $process.StandardInput.Close()
    if (-not $process.WaitForExit($timeoutMs)) { $process.Kill(); Fail "超时：$($arguments -join ' ')" }
    # 自动启动的 PastePlus 不应继承输出管道；继承了的话这里会一直等不到结尾。
    if (-not $output.Wait(5000)) { Fail "输出管道没有关闭：$($arguments -join ' ')" }
    return [pscustomobject]@{ Code = $process.ExitCode; Out = $output.Result.Trim(); Err = $errors.Result.Trim() }
}
function Invoke-Json([string[]] $arguments) {
    $result = Invoke-Exe ($arguments + '--json')
    if ($result.Code -ne 0) { Fail "$($arguments -join ' ') 退出码 $($result.Code)：$($result.Out) $($result.Err)" }
    return $result.Out | ConvertFrom-Json
}
function Set-Settings([hashtable] $values) {
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    $json = Join-Path $work 'settings.json'
    [IO.File]::WriteAllText($json, ($values | ConvertTo-Json -Depth 5), $utf8)
    python -I -c @"
import json, sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
row = db.execute('SELECT payload FROM settings WHERE id = 1').fetchone()
data = json.loads(row[0]) if row else {}
data.update(json.load(open(sys.argv[2], encoding='utf-8')))
db.execute('INSERT OR REPLACE INTO settings(id, payload, updated_at) VALUES(1, ?, ?)', (json.dumps(data).encode(), time.time()))
db.commit()
"@ (Join-Path $Data 'database.sqlite3') $json
    if ($LASTEXITCODE -ne 0) { Fail '写入设置失败' }
}

# 1. 不需要 PastePlus 在运行的命令。
$version = Invoke-Exe @('cli', '--version')
Assert ($version.Code -eq 0 -and $version.Out -match '^pasteplus \d+\.\d+') "版本号：$($version.Out)"
Assert ((Invoke-Exe @('cli', 'nope')).Code -eq 2) '未知命令退出码为 2'

# 2. 默认关闭：在运行但没打开接口时要说明怎么打开。
Set-Settings @{ enableAgentCLI = $false }
Start-Process $Exe -ArgumentList '--autostart'; Start-Sleep -Seconds 8
$off = Invoke-Exe @('cli', 'status')
Assert ($off.Code -eq 1 -and $off.Err -match 'AI & Agents') "接口关闭时的提示：$($off.Err)"

# 3. 打开接口后由命令行自动启动 PastePlus。
Set-Settings @{ enableAgentCLI = $true }
Assert ($null -eq (Get-Process PastePlus -ErrorAction SilentlyContinue)) 'PastePlus 没有在运行'
$status = Invoke-Json @('cli', 'status')
Assert ($status.running -and $status.platform -eq 'windows') "自动启动并返回状态：$($status.version)"

$marker = [Guid]::NewGuid().ToString('N')
$text = "接口测试 $marker"
$written = Invoke-Json @('cli', 'clipboard', 'copy', '--text', $text)
Assert ((Get-Clipboard -Raw).Trim() -eq $text) '文字写入系统剪贴板，中文正确'
$found = Invoke-Json @('cli', 'clipboard', 'search', $marker)
Assert ($found.count -eq 1 -and $found.items[0].id -eq $written.id -and $found.items[0].preview -eq $text) '搜索到刚写入的记录'
Assert ((Invoke-Json @('cli', 'clipboard', 'get', $written.id)).text -eq $text) '按 ID 读取全文'
Assert ((Invoke-Exe @('cli', 'clipboard', 'copy', '--text', 'x', '--group', '不存在的收藏夹')).Code -eq 1) '收藏夹不存在时报错'

# 4. 截取窗口与区域、标注图片。
Start-Process notepad; Start-Sleep -Seconds 4
$windows = @((Invoke-Json @('cli', 'windows', 'list')).windows)
Assert ($windows.Count -gt 0) "列出 $($windows.Count) 个窗口"
$target = $windows | Where-Object executable -match 'notepad' | Select-Object -First 1
if ($target) {
    $shot = Invoke-Json @('cli', 'capture', 'window', '--id', "$($target.windowID)", '-o', '窗口.png')
    Assert ((Test-Path -LiteralPath (Join-Path $work '窗口.png')) -and $shot.width -gt 100) "截取记事本 $($shot.width)×$($shot.height)，相对路径按调用目录展开"
} else { Write-Host '::warning::没有找到记事本窗口，跳过窗口截图' }
Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force
$region = Invoke-Json @('cli', 'capture', 'region', '--rect', '0,0,320,200')
Assert ($region.width -eq 320 -and $region.height -eq 200 -and (Test-Path -LiteralPath $region.outputPath)) '截取屏幕区域'
$marked = Invoke-Json @('cli', 'annotate', $region.outputPath, '--arrow', '10,10,200,150', '-o', 'marked.png')
Assert ($marked.annotationCount -eq 1 -and (Get-Item -LiteralPath (Join-Path $work 'marked.png')).Length -gt 0) '标注图片'
Assert ((Invoke-Exe @('cli', 'capture', 'region', '--rect', '0,0,50,50', '-o', 'settings.json')).Code -eq 1) '拒绝覆盖非 PNG 文件'

# 5. MCP：握手、列工具、调用工具。
$messages = @(
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}'
    '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    (@{ jsonrpc = '2.0'; id = 3; method = 'tools/call'; params = @{ name = 'clipboard_search'; arguments = @{ query = $marker } } } | ConvertTo-Json -Depth 6 -Compress)
) -join "`n"
$mcp = Invoke-Exe @('mcp') "$messages`n"
$replies = @($mcp.Out -split "`n" | ForEach-Object { $_ | ConvertFrom-Json })
Assert ($replies.Count -eq 3 -and $replies[0].result.serverInfo.name -eq 'PastePlus') 'MCP 握手，通知不回复'
Assert ($replies[1].result.tools.Count -eq 9) 'MCP 列出 9 个工具'
Assert ($replies[2].result.structuredContent.items[0].preview -eq $text) 'MCP 工具返回中文内容'

# 6. 终端命令 pasteplus.cmd：批处理会等图形程序结束，重定向的输出能拿到。
$shim = Join-Path $work 'pasteplus.cmd'
[IO.File]::WriteAllText($shim, "@`"$Exe`" cli %*`r`n", [Text.Encoding]::ASCII)
$shimOutput = cmd /d /c "`"$shim`" status --json" | Out-String
Assert ($shimOutput -match '"running":true') "通过 .cmd 调用：$($shimOutput.Trim())"

# 7. 其他程序直接连管道会被拒绝。
$pipeName = Get-ChildItem '\\.\pipe\' | Where-Object Name -like 'PastePlus_Agent_*' | Select-Object -First 1 -ExpandProperty Name
Assert ([bool] $pipeName) '接口管道存在'
$pipe = New-Object System.IO.Pipes.NamedPipeClientStream '.', $pipeName, 'InOut'
$pipe.Connect(3000)
$request = $utf8.GetBytes("{`"tool`":`"clipboard_search`",`"arguments`":{}}`n")
try { $pipe.Write($request, 0, $request.Length); $pipe.Flush() } catch { }
$reply = (New-Object System.IO.StreamReader $pipe, $utf8).ReadLine(); $pipe.Dispose()
Assert ($reply -match '"error"' -and $reply -notmatch '"items"') "拒绝其他程序直接连接：$reply"

$log = Get-ChildItem (Join-Path $Data 'Logs') -Filter 'pasteplus-*.log' | ForEach-Object {
    $stream = [IO.File]::Open($_.FullName, 'Open', 'Read', 'ReadWrite'); $reader = New-Object IO.StreamReader $stream
    $reader.ReadToEnd(); $reader.Dispose()
}
Assert (($log -join "`n") -notmatch $marker) '日志不含剪贴板内容'
Set-Settings @{ enableAgentCLI = $false }
Write-Host '外部 Agent 接口回归通过'
