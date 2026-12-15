using PastePlus.Core.Diagnostics;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;
using PastePlus.Native.Capture;
using PastePlus.Native.Ocr;
using PastePlus.Native.Processes;

namespace PastePlus.App.Services;

/// <summary>
/// 文字识别的唯一入口：按「偏好 + 架构 + 是否已下载」挑引擎。
/// </summary>
/// <remarks>
/// 系统 OCR 始终在候选里；离线引擎只有当架构受支持且运行时与当前档位模型都装好时才进候选。
/// 这样「偏好离线但没下载」会直接走系统识别，而不是先失败一次再回落，用户看不到多余的错误。
/// 只有引擎自己起不来（文件损坏、初始化失败、推理报错）才回落系统 OCR；
/// 跑通但没认出字属于正常结论，不回落——否则同一张图的结果会时好时坏。
/// 离线引擎只在识别后留一段时间（设置项 <c>OcrIdleReleaseSeconds</c>，默认 30 秒，0 表示不释放），随后释放：
/// 标准档模型常驻要 300 MB 以上，一次整屏识别还会再占 170 MB 工作内存，
/// 而重新建引擎实测只要 60–200 ms，不值得为这点延迟一直背着几百 MB。
/// </remarks>
public static class OcrService
{
    private static readonly Lock Gate = new();
    private static SettingsService? _settings;
    private static AppPaths? _paths;
    private static PpOcrEngine? _engine;
    private static string? _engineKey;
    private static Timer? _idle;

    public static bool IsSupportedArchitecture => OcrPackLayout.IsCurrentArchitectureSupported;

    public static void Initialize(SettingsService settings, AppPaths paths)
    {
        lock (Gate)
        {
            _settings = settings;
            _paths = paths;
            DisposeEngine();
        }
    }

    /// <summary>设置变了（换引擎、换档位、卸载模型）后丢掉已建引擎，下次识别重新加载。</summary>
    public static void Reset()
    {
        lock (Gate) DisposeEngine();
    }

    /// <summary>只改了空闲释放时间时刷新计时器，不销毁当前已在内存里的引擎。</summary>
    public static void UpdateIdlePolicy()
    {
        lock (Gate)
        {
            if (_engine is null) return;
            ScheduleIdleRelease();
        }
    }

    public static void Shutdown()
    {
        lock (Gate)
        {
            DisposeEngine();
            _idle?.Dispose();
            _idle = null;
            _settings = null;
            _paths = null;
        }
    }

    /// <summary>离线引擎是否可用（受支持架构 + 运行时 + 指定档位模型都在）。耗时涉及磁盘读取，应在后台线程调用。</summary>
    public static bool IsOfflineReady(OcrModelVariant variant)
    {
        if (!IsSupportedArchitecture || _paths is not { } paths) return false;
        var root = paths.Root;
        return OcrPackLayout.IsInstalled(
                   OcrPackLayout.RuntimeDirectory(root), OcrPackLayout.RuntimeFiles,
                   OcrPackLayout.RuntimeMarker, OcrPackLayout.RuntimeMarkerValue)
               && OcrPackLayout.IsInstalled(
                   OcrPackLayout.ModelDirectory(root, variant), OcrPackLayout.ModelFiles,
                   OcrPackLayout.ModelMarker, OcrPackLayout.ModelMarkerValue(variant));
    }

    /// <summary>当前实际会用的引擎（设置里选离线但没装好或架构不支持时是系统 OCR）。应在后台线程调用。</summary>
    public static OcrEngineKind ResolveEffectiveEngine()
    {
        var settings = _settings?.Current;
        if (settings is null) return OcrEngineKind.System;
        return settings.OcrEnginePreference == OcrEngineKind.PpOcrV6 && IsOfflineReady(settings.OcrModelVariant)
            ? OcrEngineKind.PpOcrV6
            : OcrEngineKind.System;
    }

    public static async Task<string> RecognizeAsync(byte[] png) =>
        (await RecognizeDetailedAsync(png).ConfigureAwait(false)).Text;

    public static async Task<(string Text, IReadOnlyList<StructuredOcrBlock> Blocks)> RecognizeDetailedAsync(byte[] png)
    {
        var settings = _settings?.Current;
        if (settings is { OcrEnginePreference: OcrEngineKind.PpOcrV6 } && IsSupportedArchitecture)
        {
            var variant = settings.OcrModelVariant;
            var ready = await Task.Run(() => IsOfflineReady(variant)).ConfigureAwait(false);
            if (ready)
            {
                try
                {
                    Log.Info($"离线识别：{OcrPackLayout.Label(variant)}");
                    var decoded = await PixelImages.DecodeAsync(png).ConfigureAwait(false);
                    if (decoded.Width <= 0 || decoded.Height <= 0) return ("", []);
                    var offlineText = await Task.Run(() => RecognizeOfflineDecoded(decoded.Pixels, decoded.Width, decoded.Height, variant)).ConfigureAwait(false);
                    IReadOnlyList<StructuredOcrBlock> offlineBlocks = string.IsNullOrWhiteSpace(offlineText)
                        ? []
                        : [new StructuredOcrBlock(offlineText, 0, 0, 1, 1)];
                    return (offlineText, offlineBlocks);
                }
                catch (Exception error)
                {
                    Log.Info($"离线识别不可用，改用系统 OCR：{error.Message}");
                }
            }
            else
            {
                Log.Info("离线识别组件未安装，改用系统 OCR");
            }
        }
        return await PixelImages.RecognizeDetailedAsync(png).ConfigureAwait(false);
    }

    private static string RecognizeOfflineDecoded(byte[] bgra, int width, int height, OcrModelVariant variant)
    {
        // 整个识别都在锁里：空闲计时器要释放引擎，必须等这次识别结束，不能在用着的时候 Dispose。
        lock (Gate)
        {
            var engine = EnsureEngine(variant);
            try
            {
                return engine.Recognize(bgra, width, height, width * 4);
            }
            finally
            {
                ScheduleIdleRelease();
            }
        }
    }

    private static PpOcrEngine EnsureEngine(OcrModelVariant variant)
    {
        var paths = _paths ?? throw new InvalidOperationException(L("文字识别服务尚未初始化。", "OCR service has not been initialized."));
        var key = $"{OcrPackLayout.FolderName(variant)}@{OcrPackLayout.ReleaseVersion}";
        if (_engine is not null && _engineKey == key) return _engine;
        DisposeEngine();
        _engine = PpOcrEngine.TryCreate(
            OcrPackLayout.RuntimeDirectory(paths.Root),
            OcrPackLayout.ModelDirectory(paths.Root, variant),
            out var error) ?? throw new InvalidOperationException(error ?? L("离线识别引擎初始化失败。", "Offline OCR engine failed to initialize."));
        _engineKey = key;
        return _engine;
    }

    /// <summary>按设置安排一次空闲释放；这期间再识别会把计时重新往后推。设为 0 表示不释放。</summary>
    private static void ScheduleIdleRelease()
    {
        _idle ??= new Timer(_ => ReleaseIdleEngine());
        var seconds = OcrEngineRelease.Normalize(_settings?.Current.OcrIdleReleaseSeconds);
        if (seconds <= 0)
        {
            _idle.Change(Timeout.Infinite, Timeout.Infinite);
            return;
        }
        _idle.Change(TimeSpan.FromSeconds(seconds), Timeout.InfiniteTimeSpan);
    }

    private static void ReleaseIdleEngine()
    {
        try
        {
            lock (Gate)
            {
                if (_engine is null) return;
                DisposeEngine();
                Log.Info("离线识别引擎闲置，已释放内存");
            }
        }
        catch (Exception error)
        {
            Log.Error("闲置释放离线识别引擎失败", error);
        }
    }

    private static void DisposeEngine()
    {
        _idle?.Change(Timeout.Infinite, Timeout.Infinite);
        if (_engine is null) return;
        _engine.Dispose();
        _engine = null;
        _engineKey = null;
        // 私有提交量已经降下来了，但工作集里的页要主动裁剪才还回系统。
        WorkingSet.Trim();
    }
}
