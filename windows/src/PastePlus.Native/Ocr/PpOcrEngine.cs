using System.Buffers;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.System.LibraryLoader;

namespace PastePlus.Native.Ocr;

public readonly record struct PpOcrDetailedLine(string Text, float MinX, float MinY, float MaxX, float MaxY);

/// <summary>
/// 离线 PP-OCRv6 的推理运行时封装（lw.PPOCR.C，MIT）。
/// </summary>
/// <remarks>
/// 运行时 DLL 和模型都是用户按需下载到数据目录的，所以用 <see cref="NativeLibrary"/> 按绝对路径加载，
/// 而不是 DllImport 常量名：没装的时候必须能干净地报错，而不是让进程起不来。
/// 结构体布局逐字段对齐 lw_infer.h，两侧不一致会静默读出垃圾字节，改这个文件前先对一遍头文件。
/// 引擎创建一次可以连续识别多次，识别调用已串行化；创建（实测 60–200 ms）与释放各付一次代价，
/// 只有 <see cref="Dispose"/> 才真正把模型和推理工作区还给系统。
/// </remarks>
public sealed unsafe class PpOcrEngine : IDisposable
{
    private const string RuntimeDllName = "lw_ppocr_c.dll";
    private const int ErrorMessageCapacity = 256;
    private const int ErrorCodeOffset = 8; // struct_size(4) + code(4)
    private const int MaxRetries = 3;

    private HMODULE _library;
    private readonly FreeFn _free;
    private readonly RunFn _run;
    private readonly InitResultFn _initResult;
    private readonly InitErrorFn _initError;
    private readonly StatusStringFn? _statusString;
    private readonly Lock _gate = new();

    private nint _ocr;
    private nint _lines;
    private uint _lineCapacity;
    private nint _text;
    private ulong _textCapacity;

    private PpOcrEngine(HMODULE library, OcrInfo info, nint ocr, Exports exports)
    {
        _library = library;
        _free = exports.Free;
        _run = exports.Run;
        _initResult = exports.InitResult;
        _initError = exports.InitError;
        _statusString = exports.StatusString;
        _ocr = ocr;
        try
        {
            EnsureCapacity((long)Math.Max(info.MaxLineCapacity, 1), (long)Math.Max(info.MaxTextCapacity, 1));
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    public static string RuntimeDllPath(string runtimeDirectory) => Path.Combine(runtimeDirectory, RuntimeDllName);

    /// <summary>加载运行时并按给定模型建引擎；失败返回 null，原因写进 <paramref name="error"/>。</summary>
    public static PpOcrEngine? TryCreate(string runtimeDirectory, string modelDirectory, out string? error)
    {
        error = null;
        if (RuntimeInformation.ProcessArchitecture != Architecture.X64)
        {
            error = L("离线 PP-OCRv6 运行时目前仅支持 Windows x64。", "The offline PP-OCRv6 runtime currently supports Windows x64 only.");
            return null;
        }
        var dllPath = Path.GetFullPath(RuntimeDllPath(runtimeDirectory));
        if (!File.Exists(dllPath))
        {
            error = L($"找不到离线识别运行时：{dllPath}", $"Offline OCR runtime not found: {dllPath}");
            return null;
        }
        HMODULE library = default;
        try
        {
            // 把运行时目录加入依赖搜索路径，确保未预装系统 VC++ 运行库的机器也能加载同目录 msvcp140/vcruntime140，同时避免当前目录 DLL 劫持。
            fixed (char* pathPtr = dllPath)
            {
                library = PInvoke.LoadLibraryEx(
                    new PCWSTR(pathPtr),
                    default,
                    LOAD_LIBRARY_FLAGS.LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_FLAGS.LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
            }
            if (library.IsNull)
            {
                var win32 = Marshal.GetLastWin32Error();
                var detail = new Win32Exception(win32).Message;
                error = L($"离线识别运行时加载失败：{detail}", $"Failed to load offline OCR runtime: {detail}");
                return null;
            }
            var exports = Exports.Resolve((nint)library.Value);
            if (exports.Failure is { } failure)
            {
                error = failure;
                PInvoke.FreeLibrary(library);
                return null;
            }

            var options = default(OcrOptions);
            exports.InitOptions(ref options);
            options.UseDirectionClassification = 1;

            var detector = Utf8(Path.Combine(modelDirectory, "det.lwm"));
            var classifier = Utf8(Path.Combine(modelDirectory, "cls.lwm"));
            var recognizer = Utf8(Path.Combine(modelDirectory, "rec.lwm"));
            var dictionary = Utf8(Path.Combine(modelDirectory, "ppocr_keys.txt"));
            var rawError = default(RawError);
            exports.InitError(ref rawError);
            try
            {
                var status = exports.Create(detector, classifier, recognizer, dictionary, ref options, out var ocr, ref rawError);
                if (status != 0)
                {
                    error = Describe(exports.StatusString, status, ref rawError, "初始化", "Initialization");
                    PInvoke.FreeLibrary(library);
                    return null;
                }
                var info = default(OcrInfo);
                // lw_ocr_info_init 只填 struct_size；容量必须再问 lw_ocr_get_info，否则是 0。
                if (exports.InitInfo is { } initInfo) initInfo(ref info);
                else info.StructSize = (uint)sizeof(OcrInfo);
                var infoStatus = exports.GetInfo(ocr, ref info);
                if (infoStatus != 0 || info.MaxLineCapacity == 0 || info.MaxTextCapacity == 0
                    || info.MaxLineCapacity > int.MaxValue || info.MaxTextCapacity > int.MaxValue)
                {
                    error = L($"离线识别引擎报告的行/文本容量无效（status {infoStatus}），模型可能与运行时版本不匹配。",
                        $"Offline OCR engine reported invalid buffer capacities (status {infoStatus}); the model pack may not match the runtime version.");
                    exports.Free(ocr);
                    PInvoke.FreeLibrary(library);
                    return null;
                }
                var engine = new PpOcrEngine(library, info, ocr, exports);
                library = default; // 所有权已移交实例
                return engine;
            }
            finally
            {
                Marshal.FreeCoTaskMem(detector);
                Marshal.FreeCoTaskMem(classifier);
                Marshal.FreeCoTaskMem(recognizer);
                Marshal.FreeCoTaskMem(dictionary);
            }
        }
        catch (Exception exception) when (exception is DllNotFoundException or EntryPointNotFoundException or BadImageFormatException or IOException or OutOfMemoryException)
        {
            if (!library.IsNull) PInvoke.FreeLibrary(library);
            error = L($"离线识别运行时加载失败：{exception.Message}", $"Failed to load offline OCR runtime: {exception.Message}");
            return null;
        }
    }

    /// <summary>
    /// 识别一张 BGRA 图，返回按行拼接的文本。
    /// </summary>
    /// <remarks>
    /// 上游 API 是 <c>lw_ocr_run_bgr_u8</c>，只吃 3 通道 BGR；直接喂 4 通道 BGRA 不会报错，
    /// 但引擎按 3 字节步进读像素，整幅图错位，实测相似度从 97.9% 掉到 73.8%（同一张图）。
    /// 所以在这里统一转成 BGR，调用方不必关心通道数。
    /// </remarks>
    public string Recognize(byte[] bgra, int width, int height, int stride)
    {
        if (width <= 0 || height <= 0) return "";
        ExecuteRun(bgra, width, height, stride, includeBoxes: false, out var text, out _);
        return text ?? "";
    }

    /// <summary>
    /// 识别一张 BGRA 图，返回按行排列的文本与外接像素框（供结构化 OCR 表格/代码对齐使用）。
    /// </summary>
    public IReadOnlyList<PpOcrDetailedLine> RecognizeDetailed(byte[] bgra, int width, int height, int stride)
    {
        if (width <= 0 || height <= 0) return [];
        ExecuteRun(bgra, width, height, stride, includeBoxes: true, out _, out var lines);
        return lines ?? [];
    }

    private void ExecuteRun(
        byte[] bgra,
        int width,
        int height,
        int stride,
        bool includeBoxes,
        out string? joinedText,
        out IReadOnlyList<PpOcrDetailedLine>? detailedLines)
    {
        if (stride < checked(width * 4) || bgra.Length < checked((long)stride * height))
            throw new ArgumentException(L("图像像素缓冲区大小与尺寸不匹配。", "Image pixel buffer does not match the specified dimensions."), nameof(bgra));
        var bgrStride = checked(width * 3);
        var bgrLength = checked(bgrStride * height);
        var bgr = ArrayPool<byte>.Shared.Rent(bgrLength);
        try
        {
            for (var row = 0; row < height; row++)
            {
                var source = row * stride;
                var target = row * bgrStride;
                for (var x = 0; x < width; x++)
                {
                    bgr[target + x * 3] = bgra[source + x * 4];
                    bgr[target + x * 3 + 1] = bgra[source + x * 4 + 1];
                    bgr[target + x * 3 + 2] = bgra[source + x * 4 + 2];
                }
            }

            lock (_gate)
            {
                if (_ocr == 0) throw new ObjectDisposedException(nameof(PpOcrEngine));
                for (var attempt = 0; attempt < MaxRetries; attempt++)
                {
                    var rawError = default(RawError);
                    _initError(ref rawError);
                    var result = default(OcrResult);
                    _initResult(ref result);
                    int status;
                    fixed (byte* bgrPtr = bgr)
                    {
                        status = _run(_ocr, (nint)bgrPtr, (nuint)bgrLength, (uint)width, (uint)height, (uint)bgrStride,
                            _lines, _lineCapacity, _text, (nuint)_textCapacity, ref result, ref rawError);
                    }
                    if (status != 0)
                    {
                        // 缓冲不够时引擎回报需要的容量，扩一次再试，不算失败。
                        if (result.RequiredLineCapacity > _lineCapacity || (ulong)result.RequiredTextCapacity > _textCapacity)
                        {
                            EnsureCapacity(Math.Max(result.RequiredLineCapacity, _lineCapacity), (long)Math.Max((ulong)result.RequiredTextCapacity, _textCapacity));
                            continue;
                        }
                        throw new InvalidOperationException(Describe(_statusString, status, ref rawError, "识别", "Recognition"));
                    }

                    if (includeBoxes)
                    {
                        joinedText = null;
                        detailedLines = ReadDetailedLines(result);
                    }
                    else
                    {
                        joinedText = ReadLines(result);
                        detailedLines = null;
                    }
                    return;
                }
                throw new InvalidOperationException(L("离线识别缓冲区不足。", "Offline OCR output buffer was insufficient."));
            }
        }
        finally
        {
            ArrayPool<byte>.Shared.Return(bgr);
        }
    }

    private string ReadLines(in OcrResult result)
    {
        var text = (byte*)_text;
        var capacity = (long)_textCapacity;
        var builder = new StringBuilder();
        var lines = (OcrLine*)_lines;
        for (var index = 0; index < result.LineCount && index < _lineCapacity; index++)
        {
            var line = lines[index];
            var offset = (long)line.TextOffset;
            var length = (long)line.TextLength;
            if (offset < 0 || length <= 0 || offset >= capacity) continue;
            if (length > capacity - offset) length = capacity - offset;
            if (builder.Length > 0) builder.Append(Environment.NewLine);
            builder.Append(Encoding.UTF8.GetString(text + offset, (int)length));
        }
        return builder.ToString();
    }

    private IReadOnlyList<PpOcrDetailedLine> ReadDetailedLines(in OcrResult result)
    {
        var text = (byte*)_text;
        var capacity = (long)_textCapacity;
        var count = (int)Math.Min(result.LineCount, _lineCapacity);
        if (count <= 0) return [];
        var list = new List<PpOcrDetailedLine>(count);
        var lines = (OcrLine*)_lines;
        for (var index = 0; index < count; index++)
        {
            var line = lines[index];
            var offset = (long)line.TextOffset;
            var length = (long)line.TextLength;
            if (offset < 0 || length <= 0 || offset >= capacity) continue;
            if (length > capacity - offset) length = capacity - offset;
            var lineText = Encoding.UTF8.GetString(text + offset, (int)length);
            var box = line.Box;
            float minX = Min4(box.X1, box.X2, box.X3, box.X4);
            float minY = Min4(box.Y1, box.Y2, box.Y3, box.Y4);
            float maxX = Max4(box.X1, box.X2, box.X3, box.X4);
            float maxY = Max4(box.Y1, box.Y2, box.Y3, box.Y4);
            if (!float.IsFinite(minX) || !float.IsFinite(minY) || !float.IsFinite(maxX) || !float.IsFinite(maxY))
            {
                minX = 0;
                minY = 0;
                maxX = 0;
                maxY = 0;
            }
            list.Add(new PpOcrDetailedLine(lineText, minX, minY, maxX, maxY));
        }
        return list;
    }

    private static float Min4(float a, float b, float c, float d) =>
        Math.Min(Math.Min(a, b), Math.Min(c, d));

    private static float Max4(float a, float b, float c, float d) =>
        Math.Max(Math.Max(a, b), Math.Max(c, d));

    private void EnsureCapacity(long lineCapacity, long textCapacity)
    {
        lineCapacity = Math.Max(lineCapacity, 1);
        textCapacity = Math.Max(textCapacity, 1024);
        if (lineCapacity > _lineCapacity)
        {
            if (_lines != 0)
            {
                Marshal.FreeHGlobal(_lines);
                _lines = 0;
                _lineCapacity = 0;
            }
            _lines = Marshal.AllocHGlobal((nint)checked(lineCapacity * sizeof(OcrLine)));
            _lineCapacity = (uint)lineCapacity;
        }
        if ((ulong)textCapacity > _textCapacity)
        {
            if (_text != 0)
            {
                Marshal.FreeHGlobal(_text);
                _text = 0;
                _textCapacity = 0;
            }
            _text = Marshal.AllocHGlobal((nint)textCapacity);
            _textCapacity = (ulong)textCapacity;
        }
    }

    private static nint Utf8(string path) => Marshal.StringToCoTaskMemUTF8(path);

    private static string Describe(StatusStringFn? statusString, int status, ref RawError error, string stageZh, string stageEn)
    {
        var message = ReadError(ref error);
        if (string.IsNullOrWhiteSpace(message) && statusString is not null)
        {
            var pointer = statusString(status);
            if (pointer != 0) message = Marshal.PtrToStringUTF8(pointer);
        }
        if (string.IsNullOrWhiteSpace(message)) message = $"status {status}";
        return L($"{stageZh}失败：{message}", $"{stageEn} failed: {message}");
    }

    private static string ReadError(ref RawError error)
    {
        fixed (RawError* pointer = &error)
        {
            var message = (byte*)pointer + ErrorCodeOffset;
            var length = 0;
            while (length < ErrorMessageCapacity && message[length] != 0) length++;
            return length == 0 ? "" : Encoding.UTF8.GetString(message, length);
        }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_ocr != 0)
            {
                try { _free(_ocr); } catch { /* 释放失败也要继续把库卸掉 */ }
                _ocr = 0;
            }
            if (_lines != 0) { Marshal.FreeHGlobal(_lines); _lines = 0; _lineCapacity = 0; }
            if (_text != 0) { Marshal.FreeHGlobal(_text); _text = 0; _textCapacity = 0; }
            if (!_library.IsNull)
            {
                PInvoke.FreeLibrary(_library);
                _library = default;
            }
        }
    }

    // ───────────── C API ─────────────

    [StructLayout(LayoutKind.Sequential)]
    private struct RawError
    {
        public uint StructSize;
        public int Code;
        public fixed byte Message[ErrorMessageCapacity];
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DetectorOptions
    {
        public uint StructSize, LimitSideLength, MaxCandidates, UseDilation;
        public float BitmapThreshold, BoxThreshold, UnclipRatio;
        public uint Reserved;
        public ulong MaxModelFileSize, MaxWorkspaceSize, MaxTensorSize, MaxImagePixels;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ClassifierOptions
    {
        public uint StructSize, Reserved;
        public ulong MaxModelFileSize, MaxWorkspaceSize, MaxTensorSize, MaxImagePixels;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RecognizerOptions
    {
        public uint StructSize, TargetWidth, Reserved0, Reserved1;
        public ulong MaxModelFileSize, MaxWorkspaceSize, MaxTensorSize, MaxImagePixels;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct OcrOptions
    {
        public uint StructSize, UseDirectionClassification;
        public float ClassifierThreshold;
        public uint WorkerCount;
        public ulong MaxCropPixels;
        public DetectorOptions Detector;
        public ClassifierOptions Classifier;
        public RecognizerOptions Recognizer;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DetectionBox
    {
        public float X1, Y1, X2, Y2, X3, Y3, X4, Y4, Score;
        public uint Reserved;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct OcrLine
    {
        public DetectionBox Box;
        public float RecognitionScore, ClassificationScore;
        public uint ClassificationLabel, AppliedRotationDegrees, EmittedCount, Reserved;
        public ulong TextOffset, TextLength;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct OcrResult
    {
        public uint StructSize, LineCount, RequiredLineCapacity, DetectedCount;
        public uint DetectorResizedWidth, DetectorResizedHeight, Reserved0, Reserved1;
        public ulong RequiredTextCapacity;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct OcrInfo
    {
        public uint StructSize, UseDirectionClassification, MaxLineCapacity, WorkerCount;
        public ulong MaxTextCapacity, MaxTextCapacityPerLine, MaxCropPixels;
    }

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate void InitOptionsFn(ref OcrOptions options);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate void InitResultFn(ref OcrResult result);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate void InitErrorFn(ref RawError error);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate void InitInfoFn(ref OcrInfo info);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int CreateFn(nint detector, nint classifier, nint recognizer, nint dictionary, ref OcrOptions options, out nint ocr, ref RawError error);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate void FreeFn(nint ocr);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int GetInfoFn(nint ocr, ref OcrInfo info);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int RunFn(nint ocr, nint source, nuint byteCount, uint width, uint height, uint stride,
        nint lines, uint lineCapacity, nint text, nuint textCapacity, ref OcrResult result, ref RawError error);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate nint StatusStringFn(int status);

    private sealed class Exports
    {
        public required CreateFn Create { get; init; }
        public required FreeFn Free { get; init; }
        public required RunFn Run { get; init; }
        public required InitOptionsFn InitOptions { get; init; }
        public required InitResultFn InitResult { get; init; }
        public required InitErrorFn InitError { get; init; }
        public required GetInfoFn GetInfo { get; init; }
        public InitInfoFn? InitInfo { get; init; }
        public StatusStringFn? StatusString { get; init; }
        public string? Failure { get; init; }

        public static Exports Resolve(nint library)
        {
            T? Symbol<T>(string name) where T : Delegate =>
                NativeLibrary.TryGetExport(library, name, out var address) ? Marshal.GetDelegateForFunctionPointer<T>(address) : null;

            var create = Symbol<CreateFn>("lw_ocr_create");
            var free = Symbol<FreeFn>("lw_ocr_free");
            var getInfo = Symbol<GetInfoFn>("lw_ocr_get_info");
            var run = Symbol<RunFn>("lw_ocr_run_bgr_u8");
            var initOptions = Symbol<InitOptionsFn>("lw_ocr_options_init");
            var initResult = Symbol<InitResultFn>("lw_ocr_result_init");
            var initError = Symbol<InitErrorFn>("lw_error_init");

            var missing = new List<string>();
            if (create is null) missing.Add("lw_ocr_create");
            if (free is null) missing.Add("lw_ocr_free");
            if (getInfo is null) missing.Add("lw_ocr_get_info");
            if (run is null) missing.Add("lw_ocr_run_bgr_u8");
            if (initOptions is null) missing.Add("lw_ocr_options_init");
            if (initResult is null) missing.Add("lw_ocr_result_init");
            if (initError is null) missing.Add("lw_error_init");

            return new Exports
            {
                Create = create!,
                Free = free!,
                Run = run!,
                InitOptions = initOptions!,
                InitResult = initResult!,
                InitError = initError!,
                GetInfo = getInfo!,
                InitInfo = Symbol<InitInfoFn>("lw_ocr_info_init"),
                StatusString = Symbol<StatusStringFn>("lw_status_string"),
                Failure = missing.Count == 0
                    ? null
                    : L($"离线识别运行时的接口不完整（缺少 {string.Join(" / ", missing)}），可能下载不完整或版本不匹配。",
                        $"Offline OCR runtime is missing required exports ({string.Join(" / ", missing)}); the download may be incomplete or mismatched."),
            };
        }
    }
}
