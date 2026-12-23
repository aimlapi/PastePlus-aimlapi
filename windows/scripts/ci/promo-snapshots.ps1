# 在 GitHub Actions Windows runner 上拍摄对外宣传用的高清中文实机截图：
# 01-history-bar.png        底部剪贴板历史卡片栏（简体中文 + 多类型真实素材卡片）
# 02-clothesline.png        晾衣架形态（全透明悬浮横杆 + 图文卡片）
# 03-screenshot-annotate.png 截图框选 + 标注（矩形/箭头）+ 悬浮中文工具条
# 04-pin-window.png         贴图 / 钉图悬浮置顶效果
# 05-portable-dir.png       绿色便携版 Portable.zip 解压目录展示
#
# 本脚本完全独立，不影响现有回归测试（ui-snapshots.ps1 / windows-ui-snapshots.yml）。
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $PortableDir,
    [Parameter(Mandatory)] [string] $Data,
    [Parameter(Mandatory)] [string] $Out,
    [string] $ReleaseTag = 'windows-v0.22.0'
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class PromoNative {
    // ────────── DPI Awareness ──────────
    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    public static readonly IntPtr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = new IntPtr(-4);

    // ────────── Display Resolution ──────────
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmDeviceName;
        public ushort dmSpecVersion;
        public ushort dmDriverVersion;
        public ushort dmSize;
        public ushort dmDriverExtra;
        public uint dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public uint dmDisplayOrientation;
        public uint dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmFormName;
        public ushort dmLogPixels;
        public uint dmBitsPerPel;
        public uint dmPelsWidth;
        public uint dmPelsHeight;
        public uint dmDisplayFlags;
        public uint dmDisplayFrequency;
        public uint dmICMMethod;
        public uint dmICMIntent;
        public uint dmMediaType;
        public uint dmDitherType;
        public uint dmReserved1;
        public uint dmReserved2;
        public uint dmPanningWidth;
        public uint dmPanningHeight;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool EnumDisplaySettings(string lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int ChangeDisplaySettingsEx(string lpszDeviceName, ref DEVMODE lpDevMode, IntPtr hwnd, uint dwflags, IntPtr lParam);

    public const int ENUM_CURRENT_SETTINGS = -1;
    public const uint DM_BITSPERPEL = 0x00040000;
    public const uint DM_PELSWIDTH = 0x00080000;
    public const uint DM_PELSHEIGHT = 0x00100000;
    public const uint CDS_UPDATEREGISTRY = 0x00000001;
    public const uint CDS_GLOBAL = 0x00000008;

    public static List<DEVMODE> ListDisplayModes() {
        var modes = new List<DEVMODE>();
        int idx = 0;
        while (true) {
            var dm = new DEVMODE();
            dm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODE));
            if (!EnumDisplaySettings(null, idx, ref dm)) break;
            modes.Add(dm);
            idx++;
        }
        return modes;
    }

    public static DEVMODE GetCurrentMode() {
        var dm = new DEVMODE();
        dm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODE));
        EnumDisplaySettings(null, ENUM_CURRENT_SETTINGS, ref dm);
        return dm;
    }

    public static int ApplyMode(DEVMODE dm) {
        dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
        return ChangeDisplaySettingsEx(null, ref dm, IntPtr.Zero, CDS_UPDATEREGISTRY | CDS_GLOBAL, IntPtr.Zero);
    }

    // ────────── Wallpaper ──────────
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, string pvParam, uint fWinIni);

    public static void SetWallpaper(string path) {
        SystemParametersInfo(0x0014, 0, path, 0x01 | 0x02);
    }

    // ────────── Input & Screen Capture ──────────
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr window);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr window, IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr target, int x, int y, int width, int height, IntPtr source, int sx, int sy, uint op);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string windowClass, string title);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr window);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern int GetWindowRgnBox(IntPtr hWnd, out RECT lpRect);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    public static void BringFront(IntPtr hwnd, int x, int y, int w, int h) {
        ShowWindow(hwnd, 9); // SW_RESTORE
        // 先短暂置顶再取消置顶，确保稳稳浮在无边框背景窗之上。
        SetWindowPos(hwnd, new IntPtr(-1), x, y, w, h, 0x0040);
        SetWindowPos(hwnd, new IntPtr(-2), x, y, w, h, 0x0040);
        BringWindowToTop(hwnd);
        SetForegroundWindow(hwnd);
    }

    public static RECT? GetPinBox() {
        var win = FindWindow(null, "PastePlus 钉图");
        if (win == IntPtr.Zero) win = FindWindow(null, "PastePlus Pin");
        if (win == IntPtr.Zero) return null;
        RECT wrect, rrect;
        if (!GetWindowRect(win, out wrect)) return null;
        if (GetWindowRgnBox(win, out rrect) != 0) {
            return new RECT {
                Left = wrect.Left + rrect.Left,
                Top = wrect.Top + rrect.Top,
                Right = wrect.Left + rrect.Right,
                Bottom = wrect.Top + rrect.Bottom
            };
        }
        return wrect;
    }

    public static void AbsDrag(int x1, int y1, int x2, int y2, int steps = 28) {
        int width = Math.Max(1, GetSystemMetrics(0));
        int height = Math.Max(1, GetSystemMetrics(1));
        mouse_event(0x8001, (x1 * 65536 + 32768) / width, (y1 * 65536 + 32768) / height, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(150);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(150);
        for (var step = 1; step <= steps; step++) {
            int nx = x1 + (x2 - x1) * step / steps;
            int ny = y1 + (y2 - y1) * step / steps;
            mouse_event(0x8001, (nx * 65536 + 32768) / width, (ny * 65536 + 32768) / height, 0, UIntPtr.Zero);
            System.Threading.Thread.Sleep(18);
        }
        System.Threading.Thread.Sleep(120);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }

    public static void Chord(params byte[] keys) {
        foreach (var key in keys) { keybd_event(key, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(25); }
        Array.Reverse(keys);
        foreach (var key in keys) { keybd_event(key, 0, 2, UIntPtr.Zero); System.Threading.Thread.Sleep(25); }
    }

    public static void KeyPress(byte key) {
        keybd_event(key, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(40);
        keybd_event(key, 0, 2, UIntPtr.Zero);
    }

    public static void Move(int x, int y) {
        SetCursorPos(x, y);
    }

    public static void Hover(int x, int y) {
        int width = Math.Max(1, GetSystemMetrics(0));
        int height = Math.Max(1, GetSystemMetrics(1));
        for (var step = 10; step >= 0; step--) {
            mouse_event(0x8001, ((x - step * 2) * 65536 + 32768) / width, ((y + step * 2) * 65536 + 32768) / height, 0, UIntPtr.Zero);
            System.Threading.Thread.Sleep(20);
        }
    }

    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        System.Threading.Thread.Sleep(80);
        mouse_event(2, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(40);
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }

    public static void Drag(int x1, int y1, int x2, int y2, int steps = 24) {
        SetCursorPos(x1, y1);
        System.Threading.Thread.Sleep(120);
        mouse_event(2, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(120);
        for (var step = 1; step <= steps; step++) {
            int nx = x1 + (x2 - x1) * step / steps;
            int ny = y1 + (y2 - y1) * step / steps;
            SetCursorPos(nx, ny);
            mouse_event(1, 0, 0, 0, UIntPtr.Zero);
            System.Threading.Thread.Sleep(16);
        }
        System.Threading.Thread.Sleep(80);
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }

    public static void Blit(IntPtr target, int width, int height) {
        var screen = GetDC(IntPtr.Zero);
        BitBlt(target, 0, 0, width, height, screen, 0, 0, 0x40CC0020);
        ReleaseDC(IntPtr.Zero, screen);
    }
}
'@

[void][PromoNative]::SetProcessDpiAwarenessContext([PromoNative]::DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)

$diag = [System.Collections.Generic.List[string]]::new()
function Log-Info([string] $msg) {
    Write-Host $msg
    $diag.Add($msg)
}

# ───────────────────────── 1. 检测中文字体 ─────────────────────────
# 优先选用 Microsoft YaHei（不带 UI 后缀）：避免 GDI+ 在 Microsoft YaHei UI 粗体下个别汉字回退为细宋体。
$installedFonts = (New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object { $_.Name }
$cjkCandidates = @('Microsoft YaHei', 'DengXian', 'SimHei', 'SimSun', 'Microsoft YaHei UI', 'NSimSun', 'Yu Gothic UI', 'Segoe UI')
$availableCjk = $cjkCandidates | Where-Object { $installedFonts -contains $_ }
$uiFont = if ($availableCjk.Count -gt 0) { $availableCjk[0] } else { 'Segoe UI' }
$monoCandidates = @('Cascadia Mono', 'Cascadia Code', 'Consolas', 'Courier New')
$monoFont = ($monoCandidates | Where-Object { $installedFonts -contains $_ } | Select-Object -First 1)
if (-not $monoFont) { $monoFont = 'Consolas' }

Log-Info "可用中文字体候选：$($availableCjk -join ', ')"
Log-Info "选用 UI 字体：$uiFont | 代码字体：$monoFont"
$fontFiles = Get-ChildItem 'C:\Windows\Fonts' -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'msyh|simsun|simhei|deng|yahei|noto' } | Select-Object -ExpandProperty Name
Log-Info "系统 Fonts 目录中文相关字体文件：$($fontFiles -join ', ')"

# ───────────────────────── 2. 切换高分宽屏分辨率 ─────────────────────────
$beforeMode = [PromoNative]::GetCurrentMode()
Log-Info "初始分辨率：$($beforeMode.dmPelsWidth)x$($beforeMode.dmPelsHeight) @ $($beforeMode.dmBitsPerPel)bpp"

$allModes = [PromoNative]::ListDisplayModes()
$uniqueModes = $allModes | Where-Object { $_.dmBitsPerPel -ge 32 -and $_.dmPelsWidth -ge 1024 } |
    Group-Object { "$($_.dmPelsWidth)x$($_.dmPelsHeight)" } |
    ForEach-Object { $_.Group | Sort-Object dmDisplayFrequency -Descending | Select-Object -First 1 } |
    Sort-Object { $_.dmPelsWidth * $_.dmPelsHeight } -Descending

Log-Info ("可用 32bpp 显示模式：" + (($uniqueModes | ForEach-Object { "$($_.dmPelsWidth)x$($_.dmPelsHeight)" }) -join ', '))

# 优先 1920x1080，其次常见高分宽屏，避免超过 1920 的无缩放超宽屏导致字体过小。
$preferredList = @(
    @(1920, 1080),
    @(1600, 900),
    @(1680, 1050),
    @(1440, 900),
    @(1600, 1024),
    @(1366, 768),
    @(1280, 720)
)
$chosenMode = $null
foreach ($pair in $preferredList) {
    $hit = $uniqueModes | Where-Object { $_.dmPelsWidth -eq $pair[0] -and $_.dmPelsHeight -eq $pair[1] } | Select-Object -First 1
    if ($hit) { $chosenMode = $hit; break }
}
if (-not $chosenMode) {
    $chosenMode = $uniqueModes | Where-Object { $_.dmPelsWidth -gt $_.dmPelsHeight -and $_.dmPelsWidth -le 1920 } | Select-Object -First 1
}
if (-not $chosenMode) {
    $chosenMode = $uniqueModes | Select-Object -First 1
}

if ($chosenMode) {
    $rc = [PromoNative]::ApplyMode($chosenMode)
    Start-Sleep -Seconds 2
    Log-Info "切换分辨率至 $($chosenMode.dmPelsWidth)x$($chosenMode.dmPelsHeight) 返回码：$rc"
}

$afterMode = [PromoNative]::GetCurrentMode()
$W = [int][PromoNative]::GetSystemMetrics(0)
$H = [int][PromoNative]::GetSystemMetrics(1)
$workArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
Log-Info "生效分辨率：${W}x${H}（DEVMODE $($afterMode.dmPelsWidth)x$($afterMode.dmPelsHeight)），工作区：$($workArea.Width)x$($workArea.Height)"

# ───────────────────────── 3. 工具函数 ─────────────────────────
$ctrl = 0x11; $alt = 0x12; $esc = 0x1B; $enter = 0x0D

function Px([double] $ratio) { return [int][Math]::Round($W * $ratio) }
function Py([double] $ratio) { return [int][Math]::Round($H * $ratio) }

function Snap([string] $name) {
    $bitmap = New-Object System.Drawing.Bitmap $W, $H
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $hdc = $graphics.GetHdc()
    [PromoNative]::Blit($hdc, $W, $H)
    $graphics.ReleaseHdc($hdc)
    $graphics.Dispose()
    $path = Join-Path $Out "$name.png"
    $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
    $sizeKb = [Math]::Round((Get-Item $path).Length / 1KB, 1)
    Log-Info "已保存截图：$name.png (${W}x${H}, ${sizeKb} KB)"
}

function Step([string] $name, [scriptblock] $action) {
    try {
        Log-Info "─── 执行步骤：$name ───"
        & $action
    } catch {
        Log-Info "::warning::步骤 $name 失败：$_"
    }
}

# 生成平滑圆角路径的辅助函数
function New-RoundRectPath([float] $x, [float] $y, [float] $w, [float] $h, [float] $r) {
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [Math]::Min($r * 2, [Math]::Min($w, $h))
    if ($d -le 0.5) {
        $path.AddRectangle([System.Drawing.RectangleF]::new($x, $y, $w, $h))
        return $path
    }
    $path.AddArc($x, $y, $d, $d, 180, 90)
    $path.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $path.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $path.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

# ───────────────────────── 4. 生成干净浅色 Win11 渐变壁纸 & 演示素材 ─────────────────────────
$assetsDir = Join-Path $env:RUNNER_TEMP 'pp-promo-assets'
New-Item -ItemType Directory -Force $assetsDir | Out-Null

# 4a. 设为系统壁纸（即使出现任何透明缝隙也能自然融合）
$wallpaperPath = Join-Path $assetsDir 'win11-light-bloom.png'
$wpBmp = New-Object System.Drawing.Bitmap $W, $H
$wpG = [System.Drawing.Graphics]::FromImage($wpBmp)
$wpG.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
$wpBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    [System.Drawing.Point]::new(0, 0),
    [System.Drawing.Point]::new($W, $H),
    [System.Drawing.Color]::FromArgb(255, 232, 239, 253),
    [System.Drawing.Color]::FromArgb(255, 245, 236, 249)
)
$blend = New-Object System.Drawing.Drawing2D.ColorBlend
$blend.Colors = @(
    [System.Drawing.Color]::FromArgb(255, 230, 238, 252),
    [System.Drawing.Color]::FromArgb(255, 244, 246, 252),
    [System.Drawing.Color]::FromArgb(255, 247, 240, 249)
)
$blend.Positions = @(0.0, 0.52, 1.0)
$wpBrush.InterpolationColors = $blend
$wpG.FillRectangle($wpBrush, 0, 0, $W, $H)
# 柔光晕点缀（克制的 Win11 Bloom 浅色氛围）
$glow1Path = New-Object System.Drawing.Drawing2D.GraphicsPath
$glow1Path.AddEllipse([int]($W * 0.58), [int](-$H * 0.15), [int]($W * 0.58), [int]($H * 0.78))
$glow1 = New-Object System.Drawing.Drawing2D.PathGradientBrush $glow1Path
$glow1.CenterColor = [System.Drawing.Color]::FromArgb(52, 167, 139, 250)
$glow1.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 167, 139, 250))
$wpG.FillPath($glow1, $glow1Path)

$glow2Path = New-Object System.Drawing.Drawing2D.GraphicsPath
$glow2Path.AddEllipse([int](-$W * 0.12), [int]($H * 0.35), [int]($W * 0.52), [int]($H * 0.72))
$glow2 = New-Object System.Drawing.Drawing2D.PathGradientBrush $glow2Path
$glow2.CenterColor = [System.Drawing.Color]::FromArgb(44, 96, 165, 250)
$glow2.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 96, 165, 250))
$wpG.FillPath($glow2, $glow2Path)

$wpG.Dispose()
$wpBmp.Save($wallpaperPath, [System.Drawing.Imaging.ImageFormat]::Png)
$wpBmp.Dispose()
[PromoNative]::SetWallpaper($wallpaperPath)

# 4b. 绘制剪贴板历史演示配图 #1：现代数据看板配图（720x480）
# 使用 TextRenderer.DrawText（Win32 GDI）绘制中文，规避 GDI+ 在英文系统下个别简体汉字回退为细字重的问题。
$textFlags = [System.Windows.Forms.TextFormatFlags]::NoPadding -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix
$chartImgPath = Join-Path $assetsDir 'quarterly-rhythm.png'
$img1 = New-Object System.Drawing.Bitmap 720, 480
$g1 = [System.Drawing.Graphics]::FromImage($img1)
$g1.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
$g1.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
$bg1 = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    [System.Drawing.Point]::new(0, 0), [System.Drawing.Point]::new(720, 480),
    [System.Drawing.Color]::FromArgb(255, 238, 242, 255),
    [System.Drawing.Color]::FromArgb(255, 245, 243, 255)
)
$g1.FillRectangle($bg1, 0, 0, 720, 480)
$card1 = New-RoundRectPath 36 36 648 408 24
$g1.FillPath([System.Drawing.Brushes]::White, $card1)
$g1.DrawPath([System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(30, 124, 58, 237), [float]2), $card1)
$pill1 = New-RoundRectPath 68 68 128 32 16
$g1.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 237, 233, 254))), $pill1)
[System.Windows.Forms.TextRenderer]::DrawText($g1, 'PASTEPLUS', [System.Drawing.Font]::new($uiFont, [float]11, [System.Drawing.FontStyle]::Bold), [System.Drawing.Point]::new(84, 75), [System.Drawing.Color]::FromArgb(255, 109, 40, 217), $textFlags)
[System.Windows.Forms.TextRenderer]::DrawText($g1, '季度节奏看板', [System.Drawing.Font]::new($uiFont, [float]24, [System.Drawing.FontStyle]::Bold), [System.Drawing.Point]::new(66, 114), [System.Drawing.Color]::FromArgb(255, 24, 28, 42), $textFlags)
[System.Windows.Forms.TextRenderer]::DrawText($g1, '核心模块进度与验收清单', [System.Drawing.Font]::new($uiFont, [float]13, [System.Drawing.FontStyle]::Regular), [System.Drawing.Point]::new(68, 162), [System.Drawing.Color]::FromArgb(255, 107, 114, 128), $textFlags)
$heights = @(92, 148, 116, 184, 214, 166, 236)
$barColors = @(
    [System.Drawing.Color]::FromArgb(255, 129, 140, 248),
    [System.Drawing.Color]::FromArgb(255, 96, 165, 250),
    [System.Drawing.Color]::FromArgb(255, 139, 92, 246),
    [System.Drawing.Color]::FromArgb(255, 99, 102, 241),
    [System.Drawing.Color]::FromArgb(255, 124, 58, 237),
    [System.Drawing.Color]::FromArgb(255, 56, 189, 248),
    [System.Drawing.Color]::FromArgb(255, 109, 40, 217)
)
for ($i = 0; $i -lt $heights.Length; $i++) {
    $bx = 76 + $i * 82
    $bh = $heights[$i]
    $by = 408 - $bh
    $bp = New-RoundRectPath $bx $by 54 $bh 12
    $g1.FillPath((New-Object System.Drawing.SolidBrush $barColors[$i]), $bp)
}
$g1.Dispose()
$img1.Save($chartImgPath, [System.Drawing.Imaging.ImageFormat]::Png)
$img1.Dispose()

# 4c. 绘制剪贴板历史演示配图 #2：品牌色彩规范卡片（720x480）
$paletteImgPath = Join-Path $assetsDir 'design-palette.png'
$img2 = New-Object System.Drawing.Bitmap 720, 480
$g2 = [System.Drawing.Graphics]::FromImage($img2)
$g2.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
$g2.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
$bg2 = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    [System.Drawing.Point]::new(0, 0), [System.Drawing.Point]::new(720, 480),
    [System.Drawing.Color]::FromArgb(255, 245, 243, 255),
    [System.Drawing.Color]::FromArgb(255, 253, 242, 248)
)
$g2.FillRectangle($bg2, 0, 0, 720, 480)
$card2 = New-RoundRectPath 36 36 648 408 24
$g2.FillPath([System.Drawing.Brushes]::White, $card2)
$g2.DrawPath([System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(28, 236, 72, 153), [float]2), $card2)
$pill2 = New-RoundRectPath 68 68 128 32 16
$g2.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 252, 231, 243))), $pill2)
[System.Windows.Forms.TextRenderer]::DrawText($g2, 'DESIGN KIT', [System.Drawing.Font]::new($uiFont, [float]11, [System.Drawing.FontStyle]::Bold), [System.Drawing.Point]::new(82, 75), [System.Drawing.Color]::FromArgb(255, 190, 24, 93), $textFlags)
[System.Windows.Forms.TextRenderer]::DrawText($g2, '界面色彩规范', [System.Drawing.Font]::new($uiFont, [float]24, [System.Drawing.FontStyle]::Bold), [System.Drawing.Point]::new(66, 114), [System.Drawing.Color]::FromArgb(255, 24, 28, 42), $textFlags)
[System.Windows.Forms.TextRenderer]::DrawText($g2, '浅色与深色双主题视觉参考', [System.Drawing.Font]::new($uiFont, [float]13, [System.Drawing.FontStyle]::Regular), [System.Drawing.Point]::new(68, 162), [System.Drawing.Color]::FromArgb(255, 107, 114, 128), $textFlags)
$swatches = @(
    @{ Color = [System.Drawing.Color]::FromArgb(255, 225, 92, 138); Label = '#E15C8A' },
    @{ Color = [System.Drawing.Color]::FromArgb(255, 234, 158, 52); Label = '#EA9E34' },
    @{ Color = [System.Drawing.Color]::FromArgb(255, 124, 58, 237); Label = '#7C3AED' },
    @{ Color = [System.Drawing.Color]::FromArgb(255, 56, 178, 124); Label = '#38B27C' }
)
for ($i = 0; $i -lt $swatches.Length; $i++) {
    $sx = 68 + $i * 150
    $sp = New-RoundRectPath $sx 212 132 152 18
    $g2.FillPath((New-Object System.Drawing.SolidBrush $swatches[$i].Color), $sp)
    [System.Windows.Forms.TextRenderer]::DrawText($g2, $swatches[$i].Label, [System.Drawing.Font]::new($monoFont, [float]11, [System.Drawing.FontStyle]::Bold), [System.Drawing.Point]::new($sx + 18, 378), [System.Drawing.Color]::FromArgb(255, 71, 85, 105), $textFlags)
}
$g2.Dispose()
$img2.Save($paletteImgPath, [System.Drawing.Imaging.ImageFormat]::Png)
$img2.Dispose()

# 4d. 生成真实合法的示例文档：产品发布清单.pdf（~26 KB）
$docsDir = Join-Path $env:USERPROFILE 'Documents'
New-Item -ItemType Directory -Force $docsDir | Out-Null
$pdfPath = Join-Path $docsDir '产品发布清单.pdf'
$paddingComment = ('% ' + ('PastePlus Release Checklist 2026 ' * 24) + "`n") * 32
$pdfContent = @"
%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >> endobj
4 0 obj << /Length 44 >> stream
BT /F1 18 Tf 72 720 Td (PastePlus Release Checklist) Tj ET
endstream endobj
$paddingComment
xref
0 5
0000000000 65535 f 
trailer << /Size 5 /Root 1 0 R >>
startxref
0
%%EOF
"@
[IO.File]::WriteAllText($pdfPath, $pdfContent, [Text.Encoding]::ASCII)

# ───────────────────────── 5. 启动干净克制的浅色渐变桌面 + 模拟中文工作台窗口 ─────────────────────────
$sceneStatePath = Join-Path $assetsDir 'scene-mode.txt'
Set-Content -Path $sceneStatePath -Value 'workspace' -Encoding UTF8

$sceneScriptPath = Join-Path $assetsDir 'scene-host.ps1'
$sceneCode = @'
param(
    [string] $WallpaperPath,
    [string] $StatePath,
    [string] $UiFont,
    [string] $MonoFont,
    [int] $ScreenW,
    [int] $ScreenH
)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);' -Name SceneDpi -Namespace Win32
[void][Win32.SceneDpi]::SetProcessDpiAwarenessContext([IntPtr](-4))

function RoundRect([float] $x, [float] $y, [float] $w, [float] $h, [float] $r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [Math]::Min($r * 2, [Math]::Min($w, $h))
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function Draw-CardShadow([System.Drawing.Graphics] $g, [float] $x, [float] $y, [float] $w, [float] $h, [float] $r) {
    for ($layer = 4; $layer -ge 1; $layer--) {
        $pad = $layer * 5
        $alpha = 18 - $layer * 3
        $sp = RoundRect ($x - $pad * 0.4) ($y + $layer * 3) ($w + $pad * 0.8) ($h + $pad * 0.6) ($r + $layer * 2)
        $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($alpha, 79, 70, 229))), $sp)
        $sp.Dispose()
    }
}

$bgImage = [System.Drawing.Image]::FromFile($WallpaperPath)
$script:currentMode = 'workspace'

$form = New-Object System.Windows.Forms.Form
$form.FormBorderStyle = 'None'
$form.StartPosition = 'Manual'
$form.Location = New-Object System.Drawing.Point 0, 0
$form.Size = New-Object System.Drawing.Size $ScreenW, $ScreenH
$form.ShowInTaskbar = $false
$form.TopMost = $false
$form.Text = 'PastePlus Workspace'
$form.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($form, $true, $null)

$form.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $g.DrawImage($bgImage, 0, 0, $ScreenW, $ScreenH)

    if ($script:currentMode -eq 'minimal') { return }

    # 计算响应当前宽屏比例的布局（全部落在上半区 y = 6%..60%，下方留足 40% 空间给底部卡片栏与晾衣架）
    $scale = [Math]::Min($ScreenW / 1920.0, $ScreenH / 1080.0)
    if ($scale -lt 0.72) { $scale = 0.72 }

    $leftX = [int]($ScreenW * 0.085)
    $topY  = [int]($ScreenH * 0.075)
    $leftW = [int]($ScreenW * 0.47)
    $leftH = [int]($ScreenH * 0.51)

    $rightX = $leftX + $leftW + [int]($ScreenW * 0.032)
    $rightY = [int]($ScreenH * 0.115)
    $rightW = [int]($ScreenW * 0.325)
    $rightH = [int]($ScreenH * 0.44)

    # ── 左卡：现代中文产品文档 / 代码协作工作台 ──
    Draw-CardShadow $g $leftX $topY $leftW $leftH (20 * $scale)
    $pLeft = RoundRect $leftX $topY $leftW $leftH (20 * $scale)
    $g.FillPath([System.Drawing.Brushes]::White, $pLeft)
    $g.DrawPath([System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(32, 99, 102, 241), [float]1.5), $pLeft)

    # 顶栏标题条
    $hdrH = [int](48 * $scale)
    $hdrBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 248, 250, 252))
    $g.SetClip($pLeft)
    $g.FillRectangle($hdrBrush, $leftX, $topY, $leftW, $hdrH)
    $g.DrawLine([System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(255, 232, 237, 245), [float]1), $leftX, $topY + $hdrH, $leftX + $leftW, $topY + $hdrH)
    $g.ResetClip()

    # 窗口状态点
    $dotY = $topY + [int](18 * $scale)
    $dotColors = @(
        [System.Drawing.Color]::FromArgb(255, 248, 113, 113),
        [System.Drawing.Color]::FromArgb(255, 251, 191, 36),
        [System.Drawing.Color]::FromArgb(255, 74, 222, 128)
    )
    for ($d = 0; $d -lt 3; $d++) {
        $g.FillEllipse((New-Object System.Drawing.SolidBrush $dotColors[$d]), $leftX + [int]((20 + $d * 18) * $scale), $dotY, [int](11 * $scale), [int](11 * $scale))
    }
    # 使用 Win32 GDI TextRenderer 绘制全部文本，保证每个简体汉字严格使用统一字重的微软雅黑，不触发 GDI+ 日文字体回退
    $tf = [System.Windows.Forms.TextFormatFlags]::NoPadding -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix

    $fNav = [System.Drawing.Font]::new($UiFont, [float](11.5 * $scale), [System.Drawing.FontStyle]::Regular)
    [System.Windows.Forms.TextRenderer]::DrawText($g, '工作台  /  季度版本发布手册', $fNav, [System.Drawing.Point]::new($leftX + [int](84 * $scale), $topY + [int](14 * $scale)), [System.Drawing.Color]::FromArgb(255, 100, 116, 139), $tf)

    # 标签胶囊
    $padX = $leftX + [int](34 * $scale)
    $curY = $topY + $hdrH + [int](26 * $scale)
    $tagPath = RoundRect $padX $curY ([int](116 * $scale)) ([int](26 * $scale)) ([int](13 * $scale))
    $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 237, 233, 254))), $tagPath)
    $fBadge = [System.Drawing.Font]::new($UiFont, [float](10 * $scale), [System.Drawing.FontStyle]::Bold)
    [System.Windows.Forms.TextRenderer]::DrawText($g, 'PASTEPLUS', $fBadge, [System.Drawing.Point]::new($padX + [int](16 * $scale), $curY + [int](5 * $scale)), [System.Drawing.Color]::FromArgb(255, 109, 40, 217), $tf)

    # 主标题与副标题
    $fTitle = [System.Drawing.Font]::new($UiFont, [float](22 * $scale), [System.Drawing.FontStyle]::Bold)
    $fSub = [System.Drawing.Font]::new($UiFont, [float](12 * $scale), [System.Drawing.FontStyle]::Regular)
    $curY += [int](38 * $scale)
    [System.Windows.Forms.TextRenderer]::DrawText($g, '季度节奏看板与桌面效率方案', $fTitle, [System.Drawing.Point]::new($padX, $curY), [System.Drawing.Color]::FromArgb(255, 15, 23, 42), $tf)
    $curY += [int](42 * $scale)
    [System.Windows.Forms.TextRenderer]::DrawText($g, '统一管理剪贴板历史、区域截图标注、置顶贴图与本地离线 OCR，开箱即用。', $fSub, [System.Drawing.Point]::new($padX, $curY), [System.Drawing.Color]::FromArgb(255, 100, 116, 139), $tf)

    # 3 个核心指标小卡片
    $curY += [int](40 * $scale)
    $metricGap = [int](16 * $scale)
    $metricW = [int](($leftW - [int](68 * $scale) - $metricGap * 2) / 3)
    $metricH = [int](86 * $scale)
    $metrics = @(
        @{ Title = '本地隐私存储'; Value = '100% 离线'; Accent = [System.Drawing.Color]::FromArgb(255, 124, 58, 237) },
        @{ Title = '启动响应耗时'; Value = '< 120 ms'; Accent = [System.Drawing.Color]::FromArgb(255, 37, 99, 235) },
        @{ Title = '多形态面板'; Value = '卡片 · 晾衣架'; Accent = [System.Drawing.Color]::FromArgb(255, 16, 185, 129) }
    )
    $fMetricLabel = [System.Drawing.Font]::new($UiFont, [float](10.5 * $scale), [System.Drawing.FontStyle]::Regular)
    $fMetricVal = [System.Drawing.Font]::new($UiFont, [float](16 * $scale), [System.Drawing.FontStyle]::Bold)
    for ($m = 0; $m -lt 3; $m++) {
        $mx = $padX + $m * ($metricW + $metricGap)
        $mp = RoundRect $mx $curY $metricW $metricH (12 * $scale)
        $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 248, 250, 252))), $mp)
        $g.DrawPath([System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(255, 226, 232, 240), [float]1), $mp)
        $g.FillRectangle((New-Object System.Drawing.SolidBrush $metrics[$m].Accent), $mx + [int](14 * $scale), $curY + [int](16 * $scale), [int](4 * $scale), [int](18 * $scale))
        [System.Windows.Forms.TextRenderer]::DrawText($g, $metrics[$m].Title, $fMetricLabel, [System.Drawing.Point]::new($mx + [int](26 * $scale), $curY + [int](15 * $scale)), [System.Drawing.Color]::FromArgb(255, 100, 116, 139), $tf)
        [System.Windows.Forms.TextRenderer]::DrawText($g, $metrics[$m].Value, $fMetricVal, [System.Drawing.Point]::new($mx + [int](14 * $scale), $curY + [int](44 * $scale)), [System.Drawing.Color]::FromArgb(255, 15, 23, 42), $tf)
    }

    # 下方清爽柱状进度区
    $curY += $metricH + [int](26 * $scale)
    $chartH = ($topY + $leftH) - $curY - [int](28 * $scale)
    if ($chartH -gt 80) {
        $chartBox = RoundRect $padX $curY ($leftW - [int](68 * $scale)) $chartH (14 * $scale)
        $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 250, 251, 255))), $chartBox)
        $g.DrawPath([System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(255, 232, 237, 247), [float]1), $chartBox)
        $bars = @(0.38, 0.56, 0.44, 0.70, 0.84, 0.63, 0.90, 0.76)
        $bColors = @(
            [System.Drawing.Color]::FromArgb(255, 129, 140, 248),
            [System.Drawing.Color]::FromArgb(255, 96, 165, 250),
            [System.Drawing.Color]::FromArgb(255, 167, 139, 250),
            [System.Drawing.Color]::FromArgb(255, 99, 102, 241),
            [System.Drawing.Color]::FromArgb(255, 124, 58, 237),
            [System.Drawing.Color]::FromArgb(255, 56, 189, 248),
            [System.Drawing.Color]::FromArgb(255, 109, 40, 217),
            [System.Drawing.Color]::FromArgb(255, 96, 165, 250)
        )
        $availW = $leftW - [int](120 * $scale)
        $stepX = $availW / $bars.Length
        $barW = [int]($stepX * 0.56)
        $baseY = $curY + $chartH - [int](18 * $scale)
        $maxBarH = $chartH - [int](42 * $scale)
        for ($i = 0; $i -lt $bars.Length; $i++) {
            $bh = [int]($maxBarH * $bars[$i])
            $bx = $padX + [int](28 * $scale) + [int]($i * $stepX)
            $bp = RoundRect $bx ($baseY - $bh) $barW $bh (8 * $scale)
            $g.FillPath((New-Object System.Drawing.SolidBrush $bColors[$i]), $bp)
        }
    }

    # ── 右卡：界面色彩规范卡片（既做桌面装饰，也是贴图/钉图演示的完美素材） ──
    Draw-CardShadow $g $rightX $rightY $rightW $rightH (20 * $scale)
    $pRight = RoundRect $rightX $rightY $rightW $rightH (20 * $scale)
    $g.FillPath([System.Drawing.Brushes]::White, $pRight)
    $g.DrawPath([System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(30, 124, 58, 237), [float]1.5), $pRight)

    $rPadX = $rightX + [int](30 * $scale)
    $rCurY = $rightY + [int](30 * $scale)
    $rBadge = RoundRect $rPadX $rCurY ([int](108 * $scale)) ([int](26 * $scale)) ([int](13 * $scale))
    $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 252, 231, 243))), $rBadge)
    [System.Windows.Forms.TextRenderer]::DrawText($g, 'DESIGN KIT', $fBadge, [System.Drawing.Point]::new($rPadX + [int](12 * $scale), $rCurY + [int](5 * $scale)), [System.Drawing.Color]::FromArgb(255, 190, 24, 93), $tf)

    $rCurY += [int](38 * $scale)
    [System.Windows.Forms.TextRenderer]::DrawText($g, '界面色彩规范', [System.Drawing.Font]::new($UiFont, [float](20 * $scale), [System.Drawing.FontStyle]::Bold), [System.Drawing.Point]::new($rPadX, $rCurY), [System.Drawing.Color]::FromArgb(255, 15, 23, 42), $tf)
    $rCurY += [int](38 * $scale)
    [System.Windows.Forms.TextRenderer]::DrawText($g, '浅色与深色双主题视觉参考', $fSub, [System.Drawing.Point]::new($rPadX, $rCurY), [System.Drawing.Color]::FromArgb(255, 100, 116, 139), $tf)

    $rCurY += [int](40 * $scale)
    $swatchGap = [int](14 * $scale)
    $swatchW = [int](($rightW - [int](60 * $scale) - $swatchGap * 3) / 4)
    $swatchH = [int]($rightH * 0.42)
    $rSwatches = @(
        @{ Color = [System.Drawing.Color]::FromArgb(255, 225, 92, 138); Hex = '#E15C8A' },
        @{ Color = [System.Drawing.Color]::FromArgb(255, 234, 158, 52); Hex = '#EA9E34' },
        @{ Color = [System.Drawing.Color]::FromArgb(255, 124, 58, 237); Hex = '#7C3AED' },
        @{ Color = [System.Drawing.Color]::FromArgb(255, 56, 178, 124); Hex = '#38B27C' }
    )
    $fHex = [System.Drawing.Font]::new($MonoFont, [float](9.5 * $scale), [System.Drawing.FontStyle]::Bold)
    for ($k = 0; $k -lt 4; $k++) {
        $sx = $rPadX + $k * ($swatchW + $swatchGap)
        $sp = RoundRect $sx $rCurY $swatchW $swatchH (14 * $scale)
        $g.FillPath((New-Object System.Drawing.SolidBrush $rSwatches[$k].Color), $sp)
        [System.Windows.Forms.TextRenderer]::DrawText($g, $rSwatches[$k].Hex, $fHex, [System.Drawing.Point]::new($sx + [int](6 * $scale), $rCurY + $swatchH + [int](10 * $scale)), [System.Drawing.Color]::FromArgb(255, 71, 85, 105), $tf)
    }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 350
$timer.Add_Tick({
    if (Test-Path $StatePath) {
        $m = (Get-Content $StatePath -Raw -ErrorAction SilentlyContinue)
        if ($m) {
            $m = $m.Trim()
            if ($m -eq 'exit') { $form.Close(); return }
            if ($m -ne $script:currentMode) {
                $script:currentMode = $m
                $form.Invalidate()
            }
        }
    }
})
$timer.Start()
[System.Windows.Forms.Application]::Run($form)
'@
Set-Content -Path $sceneScriptPath -Value $sceneCode -Encoding UTF8

$sceneProc = Start-Process pwsh -ArgumentList '-NoProfile', '-STA', '-File', $sceneScriptPath,
    '-WallpaperPath', $wallpaperPath,
    '-StatePath', $sceneStatePath,
    '-UiFont', $uiFont,
    '-MonoFont', $monoFont,
    '-ScreenW', $W,
    '-ScreenH', $H -PassThru
Start-Sleep -Seconds 3

# ───────────────────────── 6. 初始化 PastePlus 数据库并写入中文 + Paper 浅色主题设置 ─────────────────────────
function Update-PastePlusSettings([hashtable] $patch) {
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    $patchFile = Join-Path $assetsDir 'settings-patch.json'
    [IO.File]::WriteAllText($patchFile, ($patch | ConvertTo-Json -Depth 6), [Text.Encoding]::UTF8)
    $dbPath = Join-Path $Data 'database.sqlite3'
    python -I -X utf8 -c @"
import json, sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
row = db.execute('SELECT payload FROM settings WHERE id = 1').fetchone()
data = json.loads(row[0]) if row else {}
patch = json.load(open(sys.argv[2], encoding='utf-8-sig'))
for k, v in patch.items():
    if isinstance(v, dict) and isinstance(data.get(k), dict):
        data[k].update(v)
    else:
        data[k] = v
db.execute('INSERT OR REPLACE INTO settings(id, payload, updated_at) VALUES(1, ?, ?)', (json.dumps(data, ensure_ascii=False).encode('utf-8'), time.time()))
db.commit()
db.close()
"@ $dbPath $patchFile
    if ($LASTEXITCODE -ne 0) { throw '更新 PastePlus 设置失败' }
}

$env:PASTEPLUS_CAPTURE_VISIBLE = '1'
Start-Process $Exe
Start-Sleep -Seconds 7

# 写入简体中文界面、默认现代浅色（Paper）主题与截图标注样式
Update-PastePlusSettings @{
    language = 'zh-Hans'
    theme = 'paper'
    themeStyle = 'standard'
    themePalettes = @{ standard = 'paper' }
    historyPanelStyle = 'cards'
    historyPanelPlacement = 'bottom'
    lastHistoryTab = 'all'
    autoHidePanels = $true
    screenshotStyle = @{
        annotationColor = '#EF4444'
        defaultAnnotationTool = 'rectangle'
        lastAnnotationTool = 'rectangle'
        rectangleCornerRadius = 10
        cornerRadius = 12
        contentPadding = 24
        shadowEnabled = $true
    }
}

# 启动 PastePlus 开始通过真实剪贴板 API 录入演示素材
Start-Process $Exe
Start-Sleep -Seconds 7
[PromoNative]::Chord($esc)
Start-Sleep -Milliseconds 800

# ───────────────────────── 7. 灌入 10 条真实自然的演示素材（铺满 1920px 宽屏卡片栏与晾衣架） ─────────────────────────
Step 'seed-clipboard' {
    # 从旧到新依次复制（历史栏从左到右按最新倒序展示）
    # #10 常用开发命令
    [System.Windows.Forms.Clipboard]::SetText('git fetch origin && git rebase origin/main')
    Start-Sleep -Milliseconds 1300

    # #9 晴空蓝辅助色值（与前方品牌紫色彩呼应）
    [System.Windows.Forms.Clipboard]::SetText('#0EA5E9')
    Start-Sleep -Milliseconds 1300

    # #8 色彩规范配图
    $bmp2 = [System.Drawing.Image]::FromFile($paletteImgPath)
    [System.Windows.Forms.Clipboard]::SetImage($bmp2)
    $bmp2.Dispose()
    Start-Sleep -Milliseconds 1400

    # #7 团队协作短笔记
    [System.Windows.Forms.Clipboard]::SetText('下午三点同步 Windows 便携版体验反馈，重点确认高分屏截图清晰度与快捷键冲突提示。')
    Start-Sleep -Milliseconds 1300

    # #6 本地示例文档 产品发布清单.pdf
    $files = New-Object System.Collections.Specialized.StringCollection
    [void]$files.Add($pdfPath)
    [System.Windows.Forms.Clipboard]::SetFileDropList($files)
    Start-Sleep -Milliseconds 1500

    # #5 实用代码片段（TypeScript）
    $codeSnippet = @"
export async function copyText(value: string) {
  const clean = value.trim();
  await navigator.clipboard.writeText(clean);
  return clean.length;
}
"@.Trim()
    [System.Windows.Forms.Clipboard]::SetText($codeSnippet)
    Start-Sleep -Milliseconds 1300

    # #4 官网链接
    [System.Windows.Forms.Clipboard]::SetText('https://pasteplus.akang.store')
    Start-Sleep -Milliseconds 1300

    # #3 品牌色值（触发全色块颜色预览卡）
    [System.Windows.Forms.Clipboard]::SetText('#7C3AED')
    Start-Sleep -Milliseconds 1300

    # #2 现代数据看板配图
    $bmp1 = [System.Drawing.Image]::FromFile($chartImgPath)
    [System.Windows.Forms.Clipboard]::SetImage($bmp1)
    $bmp1.Dispose()
    Start-Sleep -Milliseconds 1500

    # #1 中文工作笔记（排在最左第一张）
    [System.Windows.Forms.Clipboard]::SetText('本周发版安排：周三完成双平台体验走查与便携包校验，周四更新使用指南与配图，周五推送正式版。')
    Start-Sleep -Milliseconds 1500
}

# 将剪贴板历史中每条记录的来源应用名和时间戳润色为自然日常工作场景（不留 pwsh 痕迹）
Step 'polish-history-metadata' {
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    $dbPath = Join-Path $Data 'database.sqlite3'
    python -I -X utf8 -c @"
import sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
rows = db.execute('SELECT id, kind, preview, text, url_string FROM clipboard_records ORDER BY created_at DESC').fetchall()
print(f'captured_records={len(rows)}')
now = time.time()
# 从最新（索引 0）到最旧依次赋予自然的来源应用名与错落相对时间
meta = [
    ('Notion', 18, True),
    ('Figma', 75, False),
    ('Figma', 190, True),
    ('Edge', 310, False),
    ('VS Code', 440, False),
    ('文件资源管理器', 580, False),
    ('飞书', 760, False),
    ('Figma', 980, False),
    ('Figma', 1260, False),
    ('终端', 1620, False),
]
for idx, (rid, kind, preview, text, url) in enumerate(rows):
    src, age, fav = meta[idx] if idx < len(meta) else ('记事本', 1200 + idx * 180, False)
    ts = now - age
    fav_ts = ts if fav else None
    db.execute('UPDATE clipboard_records SET source_name = ?, created_at = ?, favorited_at = ? WHERE id = ?', (src, ts, fav_ts, rid))
    print(f'  [{idx+1}] kind={kind} src={src} preview={(preview or "")[:32]!r}')
db.commit()
db.close()
"@ $dbPath
    if ($LASTEXITCODE -ne 0) { throw '润色历史记录元数据失败' }
}

# 重新启动 PastePlus（简体中文 + Paper 主题 + 卡片栏）
Start-Process $Exe
Start-Sleep -Seconds 7
[PromoNative]::Chord($esc)
Start-Sleep -Milliseconds 800

# ───────────────────────── 图 1：底部剪贴板历史卡片栏 ─────────────────────────
Step '01-history-bar' {
    # 单实例再次启动可稳定呼出历史面板
    Start-Process $Exe
    Start-Sleep -Seconds 3
    # 将鼠标移到上方留白处，避免悬停高亮干扰卡片一致性
    [PromoNative]::Move((Px 0.50), (Py 0.03))
    Start-Sleep -Milliseconds 500
    Snap '01-history-bar'
    [PromoNative]::Chord($esc)
    Start-Sleep -Seconds 1
}

# ───────────────────────── 图 2：晾衣架形态 ─────────────────────────
Step '02-clothesline' {
    Update-PastePlusSettings @{
        language = 'zh-Hans'
        theme = 'paper'
        themeStyle = 'standard'
        themePalettes = @{ standard = 'paper' }
        historyPanelStyle = 'clothesline'
        lastHistoryTab = 'all'
    }
    Start-Process $Exe
    Start-Sleep -Seconds 7
    [PromoNative]::Chord($esc)
    Start-Sleep -Milliseconds 800

    # 呼出晾衣架
    Start-Process $Exe
    Start-Sleep -Seconds 3
    # 把鼠标停在安全空白区，展示完整清爽的悬链横杆与满排卡片
    [PromoNative]::Move((Px 0.50), (Py 0.03))
    Start-Sleep -Milliseconds 600
    Snap '02-clothesline'
    [PromoNative]::Chord($esc)
    Start-Sleep -Seconds 1
}

# 切回 cards 形态继续拍截图与钉图
Update-PastePlusSettings @{
    language = 'zh-Hans'
    theme = 'paper'
    themeStyle = 'standard'
    themePalettes = @{ standard = 'paper' }
    historyPanelStyle = 'cards'
    lastHistoryTab = 'all'
}
Start-Process $Exe
Start-Sleep -Seconds 7
[PromoNative]::Chord($esc)
Start-Sleep -Seconds 1

# ───────────────────────── 图 3：截图框选 + 标注 + 悬浮工具条 ─────────────────────────
Step '03-screenshot-annotate' {
    # 先点击桌面工作区确保焦点正常
    [PromoNative]::Click((Px 0.50), (Py 0.03))
    Start-Sleep -Milliseconds 400

    [PromoNative]::Chord($ctrl, $alt, 0x53)
    Start-Sleep -Seconds 3

    # 框选左侧「季度节奏看板与桌面效率方案」完整窗口区域（留出下方充足空间放中文标注工具条）
    $sx1 = Px 0.075; $sy1 = Py 0.065
    $sx2 = Px 0.568; $sy2 = Py 0.600
    [PromoNative]::Drag($sx1, $sy1, $sx2, $sy2)
    Start-Sleep -Seconds 2

    # 画一笔利落的圆角矩形框，严丝合缝完整包住三个核心指标卡片（上下留足呼吸边距，不压字）
    [PromoNative]::KeyPress(0x52) # R = 矩形
    Start-Sleep -Milliseconds 350
    [PromoNative]::Drag((Px 0.097), (Py 0.246), (Px 0.543), (Py 0.343))
    Start-Sleep -Milliseconds 700

    # 切到箭头工具，从柱状图上方画一笔利落箭头指向指标卡片红框下沿
    [PromoNative]::KeyPress(0x41) # A = 箭头
    Start-Sleep -Milliseconds 350
    [PromoNative]::Drag((Px 0.455), (Py 0.448), (Px 0.365), (Py 0.354))
    Start-Sleep -Milliseconds 700

    # 将光标停在选区外温和空白区，避免意外弹出工具条 tooltip 遮挡
    [PromoNative]::Move((Px 0.88), (Py 0.04))
    Start-Sleep -Milliseconds 500
    Snap '03-screenshot-annotate'
    [PromoNative]::Chord($esc)
    Start-Sleep -Seconds 1
}

# ───────────────────────── 图 4：贴图 / 钉图悬浮置顶效果 ─────────────────────────
Step '04-pin-window' {
    [PromoNative]::Click((Px 0.50), (Py 0.03))
    Start-Sleep -Milliseconds 400

    [PromoNative]::Chord($ctrl, $alt, 0x53)
    Start-Sleep -Seconds 3

    # 框选右侧「界面色彩规范」精美卡片
    $px1 = Px 0.582; $py1 = Py 0.110
    $px2 = Px 0.916; $py2 = Py 0.560
    [PromoNative]::Drag($px1, $py1, $px2, $py2)
    Start-Sleep -Seconds 2

    # Ctrl+P 钉到屏幕
    [PromoNative]::Chord($ctrl, 0x50)
    Start-Sleep -Seconds 2

    # 读取真实钉图区域中心，用绝对坐标拖拽使其清晰跨叠悬浮在左侧中文主工作台窗口之上
    $pinBox = [PromoNative]::GetPinBox()
    if ($pinBox) {
        $pinCenterX = [int](($pinBox.Left + $pinBox.Right) / 2)
        $pinCenterY = [int](($pinBox.Top + $pinBox.Bottom) / 2)
        Log-Info "钉图拖动前区域：($($pinBox.Left),$($pinBox.Top))-($($pinBox.Right),$($pinBox.Bottom)) center=($pinCenterX,$pinCenterY)"
    } else {
        $pinCenterX = [int](($px1 + $px2) / 2)
        $pinCenterY = [int](($py1 + $py2) / 2)
        Log-Info "未读取到钉图区域，回退使用选区中心 ($pinCenterX,$pinCenterY)"
    }
    $targetCenterX = Px 0.475
    $targetCenterY = Py 0.615
    [PromoNative]::AbsDrag($pinCenterX, $pinCenterY, $targetCenterX, $targetCenterY, 32)
    Start-Sleep -Seconds 1
    $afterPin = [PromoNative]::GetPinBox()
    if ($afterPin) {
        Log-Info "钉图拖动后区域：($($afterPin.Left),$($afterPin.Top))-($($afterPin.Right),$($afterPin.Bottom))"
    }

    # 将光标移到左上空白区，让钉图阴影与边框干净呈现
    [PromoNative]::Move((Px 0.04), (Py 0.04))
    Start-Sleep -Milliseconds 700
    Snap '04-pin-window'

    # 清理钉图
    [PromoNative]::Click($targetCenterX, $targetCenterY)
    Start-Sleep -Milliseconds 300
    [PromoNative]::Chord($esc)
    Start-Sleep -Seconds 1
}

# ───────────────────────── 图 5：绿色便携版解压目录展示 ─────────────────────────
Step '05-portable-dir' {
    # 切换底层场景为纯净浅色渐变背景，聚焦资源管理器窗口
    Set-Content -Path $sceneStatePath -Value 'minimal' -Encoding UTF8
    Start-Sleep -Seconds 1

    # 暂时关闭 PastePlus 避免托盘或浮层干扰
    Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1

    # 优先通过 Shell.Application COM 打开目录，必要时回落到 explorer.exe
    $shell = New-Object -ComObject Shell.Application
    $shell.Open($PortableDir)
    Start-Sleep -Seconds 3

    $expHwnd = [IntPtr]::Zero
    for ($try = 0; $try -lt 25; $try++) {
        foreach ($win in @($shell.Windows())) {
            try {
                if ($win.HWND -and ($win.LocationURL -match 'PastePlus' -or $win.LocationName -match 'PastePlus')) {
                    $expHwnd = [IntPtr][int64]$win.HWND
                    break
                }
            } catch {}
        }
        if ($expHwnd -ne [IntPtr]::Zero) { break }
        $found = [PromoNative]::FindWindow('CabinetWClass', $null)
        if ($found -ne [IntPtr]::Zero) { $expHwnd = $found; break }
        if ($try -eq 6) {
            Log-Info 'Shell.Open 暂未就绪，追加执行 explorer.exe 打开便携版目录'
            Start-Process explorer.exe -ArgumentList '/e,', $PortableDir
        }
        Start-Sleep -Milliseconds 500
    }

    if ($expHwnd -ne [IntPtr]::Zero) {
        $ew = [int][Math]::Min(1080, $W * 0.60)
        $eh = [int][Math]::Min(620, $H * 0.62)
        $ex = [int](($W - $ew) / 2)
        $ey = [int](($H - $eh) / 2)
        [PromoNative]::BringFront($expHwnd, $ex, $ey, $ew, $eh)
        Start-Sleep -Seconds 2
        [PromoNative]::Move((Px 0.04), (Py 0.04))
        Start-Sleep -Milliseconds 600
        Snap '05-portable-dir'
        [PromoNative]::Chord($alt, 0x73) # Alt+F4 关闭资源管理器
        Start-Sleep -Milliseconds 500
    } else {
        $winCount = @($shell.Windows()).Count
        Log-Info "::warning::未找到资源管理器窗口（Shell.Windows 数量=$winCount），跳过 05-portable-dir.png"
    }
}

# ───────────────────────── 8. 收尾与日志留存 ─────────────────────────
Set-Content -Path $sceneStatePath -Value 'exit' -Encoding UTF8
Start-Sleep -Milliseconds 800
if ($sceneProc -and -not $sceneProc.HasExited) { Stop-Process -Id $sceneProc.Id -Force -ErrorAction SilentlyContinue }
Get-Process PastePlus -ErrorAction SilentlyContinue | Stop-Process -Force

$logs = Get-ChildItem (Join-Path $Data 'Logs') -Filter 'pasteplus-*.log' -ErrorAction SilentlyContinue | Get-Content -Raw
if ($logs) {
    Set-Content -Path (Join-Path $Out 'pasteplus.log') -Value $logs -Encoding UTF8
}
Set-Content -Path (Join-Path $Out 'promo-diagnostics.txt') -Value ($diag -join "`n") -Encoding UTF8
Log-Info "全部截图流程结束，输出目录：$Out"
Get-ChildItem $Out | Format-Table Name, Length -AutoSize
