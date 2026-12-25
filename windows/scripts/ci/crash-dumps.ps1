# 供其他回归脚本引用（. "$PSScriptRoot/crash-dumps.ps1"）：PastePlus 崩溃时让系统留下转储，再读出异常原因和调用栈。
# 界面框架直接终止进程时，应用日志里什么都没有，系统事件日志也只有出错的模块名，只能靠转储定位。
# 只在 CI 的临时机器上使用：要写 HKLM，需要管理员权限。

$script:dumpFolder = Join-Path ([IO.Path]::GetTempPath()) 'pasteplus-dumps'

function Enable-CrashDumps {
    New-Item -ItemType Directory -Force $script:dumpFolder | Out-Null
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\PastePlus.exe'
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -Path $key -Name DumpFolder -PropertyType ExpandString -Value $script:dumpFolder -Force | Out-Null
    New-ItemProperty -Path $key -Name DumpType -PropertyType DWord -Value 2 -Force | Out-Null
    New-ItemProperty -Path $key -Name DumpCount -PropertyType DWord -Value 2 -Force | Out-Null
}

# 没有转储（不是崩溃）时什么也不输出。没有调试器时把转储放进 $keepIn，随截图一起下载。
function Show-CrashDumps([string] $keepIn) {
    $dump = Get-ChildItem $script:dumpFolder -Filter '*.dmp' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($null -eq $dump) { return }
    Write-Host "==== 转储 $($dump.Name)，$([int]($dump.Length / 1MB)) MB ===="
    $debugger = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\Debuggers\x64\cdb.exe', 'C:\Program Files\Windows Kits\10\Debuggers\x64\cdb.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $debugger) {
        Write-Host '这台机器上没有 cdb.exe'
        if ($keepIn) { Compress-Archive $dump.FullName (Join-Path $keepIn 'crash.zip') -Force }
        return
    }
    $report = Join-Path $script:dumpFolder 'report.txt'
    $arguments = '-z', "`"$($dump.FullName)`"", '-y', '"srv*C:\symbols*https://msdl.microsoft.com/download/symbols"', '-logo', "`"$report`"", '-c', '"!analyze -v; .ecxr; kc 60; ~0s; kc 80; q"'
    $process = Start-Process $debugger.FullName -ArgumentList $arguments -PassThru -WindowStyle Hidden
    # 要下载系统的符号文件，最多等三分钟。
    if (-not $process.WaitForExit(180000)) { $process.Kill(); Write-Host '调试器超时，只有一部分结果' }
    Get-Content $report -ErrorAction SilentlyContinue | Where-Object { $_ -notmatch '^\s*$|^ModLoad|WARNING: Unable to verify' } | Select-Object -First 320
}
