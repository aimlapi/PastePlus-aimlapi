using System.Buffers;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Runtime.Intrinsics;

namespace PastePlus.Core.Presentation;

/// <summary>
/// 将 Windows scRGB（RGBA16F，线性 1.0 = 80 nits）HDR 帧色调映射并编码为标准 sRGB BGRA8。
/// 采用精确 sRGB 量化阈值表 + 4096 下界 LUT、64K 半精度直查快路径及大帧按行块并行加速，
/// 全程纯安全托管代码、100% Native AOT 兼容，可在 macOS / Linux 单元测试直接运行。
/// 拐点压缩会把 SDR 白压暗到 243，抓帧时经 <see cref="ConvertCapturedFrameToBgra8"/> 只在真有 HDR 高光时才压缩。
/// </summary>
public static class HdrToneMapper
{
    public const double DefaultSdrWhiteLevelNits = 80.0;
    public const float DefaultKnee = 0.80f;

    /// <summary>亮度超过 SDR 白多少倍才算 HDR 高光；1% 以内的超出在 8-bit 输出里与白色无异（与 macOS 一致）。</summary>
    public const float HighlightThresholdScale = 1.01f;

    /// <summary>高光像素至少占整帧多少才值得压缩：压缩会让整帧 SDR 内容变暗，零星亮点直接缩回白色即可（与 macOS 一致）。</summary>
    public const double MinimumHighlightFraction = 0.001;

    /// <summary>不压缩高光时的拐点：SDR 范围原样还原，偶尔超出 SDR 白的像素按最大分量等比缩回白色。</summary>
    public const float SdrPassthroughKnee = 1f;

    /// <summary>抓帧转换结果：是否做了高光压缩，以及亮度超过 SDR 白的像素数。</summary>
    public readonly record struct FrameConversion(bool ToneMapped, long HighlightPixels);

    private const int ParallelPixelThreshold = 65_536;
    private const int MinRowsPerBand = 64;
    private const int MaxBandSourceBytes = 1_048_576; // 1 MiB，适配 ArrayPool.Shared 池化上限

    /// <summary>
    /// 将单像素线性 scRGB 颜色经 SDR 白电平反归一化、亮度/色相保持软拐点压缩和精确 sRGB OETF 转为 8-bit sRGB。
    /// </summary>
    public static (byte R, byte G, byte B) ToneMapPixel(
        float r,
        float g,
        float b,
        double sdrWhiteLevelNits = DefaultSdrWhiteLevelNits,
        float knee = DefaultKnee)
    {
        var invSdrScale = ComputeInverseSdrScale(sdrWhiteLevelNits);
        var clampedKnee = ClampKnee(knee);
        return ToneMapPixelCoreFast(
            r,
            g,
            b,
            invSdrScale,
            clampedKnee,
            SrgbQuantizeTables.Thresholds,
            SrgbQuantizeTables.LowerBoundLut);
    }

    /// <summary>将紧密排列的 RGBA16F（每像素 4 个 <see cref="Half"/>）缓冲区转换为紧密排列的 BGRA8。</summary>
    public static void ConvertRgba16FToBgra8(
        ReadOnlySpan<Half> rgba16f,
        Span<byte> bgra8,
        int width,
        int height,
        double sdrWhiteLevelNits = DefaultSdrWhiteLevelNits,
        float knee = DefaultKnee)
    {
        ValidateDimensions(width, height);
        var bytes = MemoryMarshal.AsBytes(rgba16f);
        ConvertRgba16FToBgra8(
            bytes,
            checked(width * 8),
            bgra8,
            checked(width * 4),
            width,
            height,
            sdrWhiteLevelNits,
            knee);
    }

    /// <summary>
    /// 将带行步长的 RGBA16F 源缓冲区（如 DXGI 映射纹理）转换为 BGRA8 缓冲区（A 通道固定 255）。
    /// </summary>
    public static void ConvertRgba16FToBgra8(
        ReadOnlySpan<byte> rgba16fSource,
        int sourceStrideBytes,
        Span<byte> bgra8Destination,
        int destinationStrideBytes,
        int width,
        int height,
        double sdrWhiteLevelNits = DefaultSdrWhiteLevelNits,
        float knee = DefaultKnee)
    {
        ValidateDimensions(width, height);
        var minSourceStride = checked(width * 8);
        var minDestinationStride = checked(width * 4);
        if (sourceStrideBytes < minSourceStride)
            throw new ArgumentOutOfRangeException(nameof(sourceStrideBytes));
        if (destinationStrideBytes < minDestinationStride)
            throw new ArgumentOutOfRangeException(nameof(destinationStrideBytes));

        var requiredSourceBytes = checked((long)(height - 1) * sourceStrideBytes + minSourceStride);
        if (rgba16fSource.Length < requiredSourceBytes)
            throw new ArgumentException("Source buffer is smaller than required dimensions and stride.", nameof(rgba16fSource));

        var requiredDestinationBytes = checked((long)(height - 1) * destinationStrideBytes + minDestinationStride);
        if (bgra8Destination.Length < requiredDestinationBytes)
            throw new ArgumentException("Destination buffer is smaller than required dimensions and stride.", nameof(bgra8Destination));

        var invSdrScale = ComputeInverseSdrScale(sdrWhiteLevelNits);
        var clampedKnee = ClampKnee(knee);
        var useDirectHalfLut = invSdrScale == 1f;
        ushort kneeHalfBits = 0;
        byte[]? halfLut = null;
        if (useDirectHalfLut)
        {
            kneeHalfBits = ComputeKneeHalfBits(clampedKnee);
            halfLut = HalfToSrgbLut.Table;
        }

        var thresholds = SrgbQuantizeTables.Thresholds;
        var lowerBoundLut = SrgbQuantizeTables.LowerBoundLut;
        var bandCount = ComputeParallelBandCount(width, height);
        if (bandCount <= 1)
        {
            ConvertRgba16FRows(
                rgba16fSource,
                sourceStrideBytes,
                bgra8Destination,
                destinationStrideBytes,
                width,
                0,
                height,
                invSdrScale,
                clampedKnee,
                useDirectHalfLut,
                kneeHalfBits,
                halfLut,
                thresholds,
                lowerBoundLut);
            return;
        }

        var idealRowsPerBand = (height + bandCount - 1) / bandCount;
        var maxRowsByBudget = Math.Max(1, MaxBandSourceBytes / minSourceStride);
        var rowsPerWaveBand = Math.Min(idealRowsPerBand, maxRowsByBudget);
        var srcBandByteLength = checked(rowsPerWaveBand * minSourceStride);
        var dstBandByteLength = checked(rowsPerWaveBand * minDestinationStride);

        var srcBuffers = new byte[bandCount][];
        var dstBuffers = new byte[bandCount][];
        var bandRowCounts = new int[bandCount];
        var bandRowStarts = new int[bandCount];

        try
        {
            for (var i = 0; i < bandCount; i++)
            {
                srcBuffers[i] = ArrayPool<byte>.Shared.Rent(srcBandByteLength);
                dstBuffers[i] = ArrayPool<byte>.Shared.Rent(dstBandByteLength);
            }

            var waveRow = 0;
            while (waveRow < height)
            {
                var remainingRows = height - waveRow;
                if (remainingRows <= rowsPerWaveBand)
                {
                    ConvertRgba16FRows(
                        rgba16fSource,
                        sourceStrideBytes,
                        bgra8Destination,
                        destinationStrideBytes,
                        width,
                        waveRow,
                        height,
                        invSdrScale,
                        clampedKnee,
                        useDirectHalfLut,
                        kneeHalfBits,
                        halfLut,
                        thresholds,
                        lowerBoundLut);
                    break;
                }

                var activeBands = 0;
                for (var b = 0; b < bandCount && waveRow < height; b++)
                {
                    var rows = Math.Min(rowsPerWaveBand, height - waveRow);
                    bandRowStarts[b] = waveRow;
                    bandRowCounts[b] = rows;
                    CopyRowsToPacked(rgba16fSource, sourceStrideBytes, waveRow, rows, minSourceStride, srcBuffers[b]);
                    waveRow += rows;
                    activeBands++;
                }

                Parallel.For(0, activeBands, b =>
                {
                    var rows = bandRowCounts[b];
                    ConvertRgba16FRows(
                        srcBuffers[b].AsSpan(0, rows * minSourceStride),
                        minSourceStride,
                        dstBuffers[b].AsSpan(0, rows * minDestinationStride),
                        minDestinationStride,
                        width,
                        0,
                        rows,
                        invSdrScale,
                        clampedKnee,
                        useDirectHalfLut,
                        kneeHalfBits,
                        halfLut,
                        thresholds,
                        lowerBoundLut);
                });

                for (var b = 0; b < activeBands; b++)
                {
                    CopyPackedToRows(
                        dstBuffers[b],
                        bandRowCounts[b],
                        minDestinationStride,
                        bgra8Destination,
                        destinationStrideBytes,
                        bandRowStarts[b]);
                }
            }
        }
        finally
        {
            for (var i = 0; i < bandCount; i++)
            {
                if (srcBuffers[i] is { } srcBuf) ArrayPool<byte>.Shared.Return(srcBuf);
                if (dstBuffers[i] is { } dstBuf) ArrayPool<byte>.Shared.Return(dstBuf);
            }
        }
    }

    /// <summary>将紧密排列的 RGBA32F（每像素 4 个 <see cref="float"/>）缓冲区转换为紧密排列的 BGRA8。</summary>
    public static void ConvertRgbaFloatToBgra8(
        ReadOnlySpan<float> rgbaFloat,
        Span<byte> bgra8,
        int width,
        int height,
        double sdrWhiteLevelNits = DefaultSdrWhiteLevelNits,
        float knee = DefaultKnee)
    {
        ValidateDimensions(width, height);
        var requiredFloats = checked((long)width * height * 4);
        if (rgbaFloat.Length < requiredFloats)
            throw new ArgumentException("Source float buffer is smaller than required dimensions.", nameof(rgbaFloat));
        var requiredBytes = checked((long)width * height * 4);
        if (bgra8.Length < requiredBytes)
            throw new ArgumentException("Destination buffer is smaller than required dimensions.", nameof(bgra8));

        var invSdrScale = ComputeInverseSdrScale(sdrWhiteLevelNits);
        var clampedKnee = ClampKnee(knee);
        var thresholds = SrgbQuantizeTables.Thresholds;
        var lowerBoundLut = SrgbQuantizeTables.LowerBoundLut;

        var bandCount = ComputeParallelBandCount(width, height);
        if (bandCount <= 1)
        {
            ConvertRgbaFloatSpan(
                rgbaFloat,
                bgra8,
                width * height,
                invSdrScale,
                clampedKnee,
                thresholds,
                lowerBoundLut);
            return;
        }

        var floatsPerRow = checked(width * 4);
        var bytesPerRow = checked(width * 4);
        var idealRowsPerBand = (height + bandCount - 1) / bandCount;
        var maxRowsByBudget = Math.Max(1, MaxBandSourceBytes / (floatsPerRow * sizeof(float)));
        var rowsPerWaveBand = Math.Min(idealRowsPerBand, maxRowsByBudget);
        var srcBandFloatLength = checked(rowsPerWaveBand * floatsPerRow);
        var dstBandByteLength = checked(rowsPerWaveBand * bytesPerRow);

        var srcBuffers = new float[bandCount][];
        var dstBuffers = new byte[bandCount][];
        var bandRowCounts = new int[bandCount];
        var bandRowStarts = new int[bandCount];

        try
        {
            for (var i = 0; i < bandCount; i++)
            {
                srcBuffers[i] = ArrayPool<float>.Shared.Rent(srcBandFloatLength);
                dstBuffers[i] = ArrayPool<byte>.Shared.Rent(dstBandByteLength);
            }

            var waveRow = 0;
            while (waveRow < height)
            {
                var remainingRows = height - waveRow;
                if (remainingRows <= rowsPerWaveBand)
                {
                    var floatOffset = waveRow * floatsPerRow;
                    var byteOffset = waveRow * bytesPerRow;
                    ConvertRgbaFloatSpan(
                        rgbaFloat.Slice(floatOffset, remainingRows * floatsPerRow),
                        bgra8.Slice(byteOffset, remainingRows * bytesPerRow),
                        remainingRows * width,
                        invSdrScale,
                        clampedKnee,
                        thresholds,
                        lowerBoundLut);
                    break;
                }

                var activeBands = 0;
                for (var b = 0; b < bandCount && waveRow < height; b++)
                {
                    var rows = Math.Min(rowsPerWaveBand, height - waveRow);
                    bandRowStarts[b] = waveRow;
                    bandRowCounts[b] = rows;
                    rgbaFloat.Slice(waveRow * floatsPerRow, rows * floatsPerRow).CopyTo(srcBuffers[b]);
                    waveRow += rows;
                    activeBands++;
                }

                Parallel.For(0, activeBands, b =>
                {
                    var rows = bandRowCounts[b];
                    ConvertRgbaFloatSpan(
                        srcBuffers[b].AsSpan(0, rows * floatsPerRow),
                        dstBuffers[b].AsSpan(0, rows * bytesPerRow),
                        rows * width,
                        invSdrScale,
                        clampedKnee,
                        thresholds,
                        lowerBoundLut);
                });

                for (var b = 0; b < activeBands; b++)
                {
                    var rows = bandRowCounts[b];
                    dstBuffers[b].AsSpan(0, rows * bytesPerRow)
                        .CopyTo(bgra8.Slice(bandRowStarts[b] * bytesPerRow, rows * bytesPerRow));
                }
            }
        }
        finally
        {
            for (var i = 0; i < bandCount; i++)
            {
                if (srcBuffers[i] is { } srcBuf) ArrayPool<float>.Shared.Return(srcBuf);
                if (dstBuffers[i] is { } dstBuf) ArrayPool<byte>.Shared.Return(dstBuf);
            }
        }
    }

    /// <summary>
    /// 把抓到的 scRGB 帧转为 BGRA8：先统计亮度超过 SDR 白的高光像素，够多才做拐点压缩；
    /// 否则按 SDR 白电平原样还原，桌面白色保持 255。只开着 Windows HDR、画面里没有 HDR 内容时不再整帧发灰。
    /// </summary>
    public static FrameConversion ConvertCapturedFrameToBgra8(
        ReadOnlySpan<byte> rgba16fSource,
        int sourceStrideBytes,
        Span<byte> bgra8Destination,
        int destinationStrideBytes,
        int width,
        int height,
        double sdrWhiteLevelNits = DefaultSdrWhiteLevelNits)
    {
        var highlightPixels = CountHighlightPixelsRgba16F(rgba16fSource, sourceStrideBytes, width, height, sdrWhiteLevelNits);
        var toneMap = ShouldToneMap(highlightPixels, width, height);
        ConvertRgba16FToBgra8(
            rgba16fSource,
            sourceStrideBytes,
            bgra8Destination,
            destinationStrideBytes,
            width,
            height,
            sdrWhiteLevelNits,
            toneMap ? DefaultKnee : SdrPassthroughKnee);
        return new FrameConversion(toneMap, highlightPixels);
    }

    /// <summary>
    /// 统计带行步长 RGBA16F 帧中亮度超过 <see cref="HighlightThresholdScale"/> 倍 SDR 白的像素数；Alpha、NaN 与负值不计。
    /// scRGB 用 sRGB 原色，广色域 SDR 饱和色（如 P3 红）单个通道也会超过 SDR 白，所以按亮度而不是最大分量判断；
    /// macOS 以 Display P3 抓帧，按最大分量判断即可。
    /// </summary>
    public static long CountHighlightPixelsRgba16F(
        ReadOnlySpan<byte> rgba16fSource,
        int sourceStrideBytes,
        int width,
        int height,
        double sdrWhiteLevelNits = DefaultSdrWhiteLevelNits)
    {
        ValidateDimensions(width, height);
        var minSourceStride = checked(width * 8);
        if (sourceStrideBytes < minSourceStride)
            throw new ArgumentOutOfRangeException(nameof(sourceStrideBytes));
        var requiredSourceBytes = checked((long)(height - 1) * sourceStrideBytes + minSourceStride);
        if (rgba16fSource.Length < requiredSourceBytes)
            throw new ArgumentException("Source buffer is smaller than required dimensions and stride.", nameof(rgba16fSource));

        // 阈值换回 scRGB 原始单位（SDR 白 = 白电平 / 80 nits），逐像素不必再乘系数。
        var threshold = HighlightThresholdScale / ComputeInverseSdrScale(sdrWhiteLevelNits);
        var thresholdBits = HalfBitsAtOrBelow(threshold);
        // 非负半精度的位模式与数值同序：超过阈值即位模式落在 (thresholdBits, +Inf]；负值与 NaN 都在 +Inf(0x7C00) 之上。
        var firstHighlightBits = unchecked((ushort)(thresholdBits + 1));
        var highlightBitsSpan = unchecked((ushort)(0x7C00 - thresholdBits));

        long count = 0;
        for (var row = 0; row < height; row++)
        {
            var pixels = MemoryMarshal.Cast<byte, ushort>(rgba16fSource.Slice(row * sourceStrideBytes, minSourceStride));
            var index = 0;
            if (Vector128.IsHardwareAccelerated)
            {
                var first = Vector128.Create(firstHighlightBits);
                var span = Vector128.Create(highlightBitsSpan);
                var rgbLanes = Vector128.Create((ushort)0xFFFF, 0xFFFF, 0xFFFF, 0, 0xFFFF, 0xFFFF, 0xFFFF, 0);
                // 两个像素一组：三个通道都没超过阈值（桌面上几乎所有像素）时整组跳过。
                for (; index + 8 <= pixels.Length; index += 8)
                {
                    var candidates = Vector128.LessThan(Vector128.Create(pixels.Slice(index, 8)) - first, span) & rgbLanes;
                    if (candidates == Vector128<ushort>.Zero)
                        continue;
                    count += HighlightPixel(pixels, index, firstHighlightBits, highlightBitsSpan, threshold)
                        + HighlightPixel(pixels, index + 4, firstHighlightBits, highlightBitsSpan, threshold);
                }
            }

            for (; index < pixels.Length; index += 4)
                count += HighlightPixel(pixels, index, firstHighlightBits, highlightBitsSpan, threshold);
        }

        return count;
    }

    /// <summary>高光像素是否多到值得压缩整帧（至少占 <see cref="MinimumHighlightFraction"/>）。</summary>
    public static bool ShouldToneMap(long highlightPixelCount, int width, int height)
    {
        if (width <= 0 || height <= 0 || highlightPixelCount <= 0)
            return false;
        var minimum = Math.Max(1.0, Math.Ceiling((double)width * height * MinimumHighlightFraction));
        return highlightPixelCount >= minimum;
    }

    /// <summary>根据显示器 SDR 白电平（nits）计算 scRGB 反归一化系数：1 / max(nits / 80, 1)。</summary>
    public static float ComputeInverseSdrScale(double sdrWhiteLevelNits)
    {
        if (!double.IsFinite(sdrWhiteLevelNits) || sdrWhiteLevelNits <= DefaultSdrWhiteLevelNits)
            return 1f;
        var scale = Math.Max(sdrWhiteLevelNits / DefaultSdrWhiteLevelNits, 1.0);
        return (float)(1.0 / scale);
    }

    /// <summary>精确 IEC 61966-2-1 sRGB OETF 转换（线性 [0, 1] → sRGB [0, 1]）。</summary>
    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    public static float LinearToSrgb(float linear)
    {
        if (float.IsNaN(linear) || linear <= 0f) return 0f;
        if (linear >= 1f) return 1f;
        return linear <= 0.0031308f
            ? linear * 12.92f
            : 1.055f * MathF.Pow(linear, 1f / 2.4f) - 0.055f;
    }

    private static int ComputeParallelBandCount(int width, int height)
    {
        if ((long)width * height < ParallelPixelThreshold || height < MinRowsPerBand)
            return 1;
        var cores = Math.Max(1, Environment.ProcessorCount);
        return Math.Min(cores, Math.Max(1, height / MinRowsPerBand));
    }

    private static ushort ComputeKneeHalfBits(float clampedKnee) => HalfBitsAtOrBelow(clampedKnee);

    /// <summary>不大于 <paramref name="value"/> 的最大正半精度位模式。</summary>
    private static ushort HalfBitsAtOrBelow(float value)
    {
        var candidate = BitConverter.HalfToUInt16Bits((Half)value);
        // (Half)value 可能向上舍入到略大于 value，向下微调保证 <= candidate 的正半精度均不超过 value。
        while (candidate > 0 && (float)BitConverter.UInt16BitsToHalf(candidate) > value)
            candidate--;
        return candidate;
    }

    /// <summary>单个像素是否为高光：先按位模式快速排除三通道都没超阈值的像素，再按 Rec. 709 亮度判断。</summary>
    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static int HighlightPixel(
        ReadOnlySpan<ushort> pixels,
        int index,
        ushort firstHighlightBits,
        ushort highlightBitsSpan,
        float threshold)
    {
        var rBits = pixels[index];
        var gBits = pixels[index + 1];
        var bBits = pixels[index + 2];
        if (unchecked((ushort)(rBits - firstHighlightBits)) >= highlightBitsSpan
            && unchecked((ushort)(gBits - firstHighlightBits)) >= highlightBitsSpan
            && unchecked((ushort)(bBits - firstHighlightBits)) >= highlightBitsSpan)
        {
            return 0;
        }

        var luminance = 0.2126f * SanitizeChannel((float)BitConverter.UInt16BitsToHalf(rBits))
            + 0.7152f * SanitizeChannel((float)BitConverter.UInt16BitsToHalf(gBits))
            + 0.0722f * SanitizeChannel((float)BitConverter.UInt16BitsToHalf(bBits));
        return luminance > threshold ? 1 : 0;
    }

    private static void CopyRowsToPacked(
        ReadOnlySpan<byte> source,
        int sourceStrideBytes,
        int rowStart,
        int rowCount,
        int minSourceStride,
        byte[] packedDestination)
    {
        if (sourceStrideBytes == minSourceStride)
        {
            source.Slice(rowStart * sourceStrideBytes, rowCount * minSourceStride).CopyTo(packedDestination);
            return;
        }

        for (var r = 0; r < rowCount; r++)
        {
            source.Slice((rowStart + r) * sourceStrideBytes, minSourceStride)
                .CopyTo(packedDestination.AsSpan(r * minSourceStride, minSourceStride));
        }
    }

    private static void CopyPackedToRows(
        byte[] packedSource,
        int rowCount,
        int minDestinationStride,
        Span<byte> destination,
        int destinationStrideBytes,
        int rowStart)
    {
        if (destinationStrideBytes == minDestinationStride)
        {
            packedSource.AsSpan(0, rowCount * minDestinationStride)
                .CopyTo(destination.Slice(rowStart * destinationStrideBytes, rowCount * minDestinationStride));
            return;
        }

        for (var r = 0; r < rowCount; r++)
        {
            packedSource.AsSpan(r * minDestinationStride, minDestinationStride)
                .CopyTo(destination.Slice((rowStart + r) * destinationStrideBytes, minDestinationStride));
        }
    }

    private static void ConvertRgba16FRows(
        ReadOnlySpan<byte> rgba16fSource,
        int sourceStrideBytes,
        Span<byte> bgra8Destination,
        int destinationStrideBytes,
        int width,
        int rowStart,
        int rowEnd,
        float invSdrScale,
        float clampedKnee,
        bool useDirectHalfLut,
        ushort kneeHalfBits,
        byte[]? halfLut,
        float[] thresholds,
        byte[] lowerBoundLut)
    {
        var minSourceStride = width * 8;
        var minDestinationStride = width * 4;

        if (useDirectHalfLut && halfLut is not null)
        {
            for (var row = rowStart; row < rowEnd; row++)
            {
                var srcRow = MemoryMarshal.Cast<byte, ushort>(
                    rgba16fSource.Slice(row * sourceStrideBytes, minSourceStride));
                var dstRow = bgra8Destination.Slice(row * destinationStrideBytes, minDestinationStride);

                var srcIndex = 0;
                var dstIndex = 0;
                for (var col = 0; col < width; col++)
                {
                    var rBits = srcRow[srcIndex];
                    var gBits = srcRow[srcIndex + 1];
                    var bBits = srcRow[srcIndex + 2];

                    if (rBits <= kneeHalfBits && gBits <= kneeHalfBits && bBits <= kneeHalfBits)
                    {
                        dstRow[dstIndex] = halfLut[bBits];
                        dstRow[dstIndex + 1] = halfLut[gBits];
                        dstRow[dstIndex + 2] = halfLut[rBits];
                        dstRow[dstIndex + 3] = 255;
                    }
                    else
                    {
                        var (r, g, b) = ToneMapPixelCoreFast(
                            (float)BitConverter.UInt16BitsToHalf(rBits),
                            (float)BitConverter.UInt16BitsToHalf(gBits),
                            (float)BitConverter.UInt16BitsToHalf(bBits),
                            invSdrScale,
                            clampedKnee,
                            thresholds,
                            lowerBoundLut);

                        dstRow[dstIndex] = b;
                        dstRow[dstIndex + 1] = g;
                        dstRow[dstIndex + 2] = r;
                        dstRow[dstIndex + 3] = 255;
                    }

                    srcIndex += 4;
                    dstIndex += 4;
                }
            }

            return;
        }

        for (var row = rowStart; row < rowEnd; row++)
        {
            var srcRow = MemoryMarshal.Cast<byte, Half>(
                rgba16fSource.Slice(row * sourceStrideBytes, minSourceStride));
            var dstRow = bgra8Destination.Slice(row * destinationStrideBytes, minDestinationStride);

            var srcIndex = 0;
            var dstIndex = 0;
            for (var col = 0; col < width; col++)
            {
                var (r, g, b) = ToneMapPixelCoreFast(
                    (float)srcRow[srcIndex],
                    (float)srcRow[srcIndex + 1],
                    (float)srcRow[srcIndex + 2],
                    invSdrScale,
                    clampedKnee,
                    thresholds,
                    lowerBoundLut);

                dstRow[dstIndex] = b;
                dstRow[dstIndex + 1] = g;
                dstRow[dstIndex + 2] = r;
                dstRow[dstIndex + 3] = 255;

                srcIndex += 4;
                dstIndex += 4;
            }
        }
    }

    private static void ConvertRgbaFloatSpan(
        ReadOnlySpan<float> rgbaFloat,
        Span<byte> bgra8,
        int pixelCount,
        float invSdrScale,
        float clampedKnee,
        float[] thresholds,
        byte[] lowerBoundLut)
    {
        for (var i = 0; i < pixelCount; i++)
        {
            var offset = i * 4;
            var (r, g, b) = ToneMapPixelCoreFast(
                rgbaFloat[offset],
                rgbaFloat[offset + 1],
                rgbaFloat[offset + 2],
                invSdrScale,
                clampedKnee,
                thresholds,
                lowerBoundLut);

            bgra8[offset] = b;
            bgra8[offset + 1] = g;
            bgra8[offset + 2] = r;
            bgra8[offset + 3] = 255;
        }
    }

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static (byte R, byte G, byte B) ToneMapPixelCoreFast(
        float rawR,
        float rawG,
        float rawB,
        float invSdrScale,
        float knee,
        float[] thresholds,
        byte[] lowerBoundLut)
    {
        // Step 1: 清洗 NaN / 负值并按 SDR 白电平反归一化，使 SDR 桌面内容落回 [0, 1]。
        var r = SanitizeChannel(rawR) * invSdrScale;
        var g = SanitizeChannel(rawG) * invSdrScale;
        var b = SanitizeChannel(rawB) * invSdrScale;

        // Step 2: [0, knee] 保持 1:1 线性零偏移；> knee 按最大分量等比做 C1 平滑 Reinhard 压缩，
        // 保证三通道比例（色相/饱和度）完全一致且不超出 1.0 发生硬裁切或泛白。
        var peak = MathF.Max(r, MathF.Max(g, b));
        if (peak > knee)
        {
            var headroom = 1f - knee;
            var excess = peak - knee;
            var compressedPeak = knee + headroom * (excess / (excess + headroom));
            var scale = compressedPeak / peak;
            r *= scale;
            g *= scale;
            b *= scale;
        }

        // Step 3: 精确 sRGB 量化阈值表 + 4096 下界 LUT（与逐像素 MathF.Pow 位级一致）。
        return (
            QuantizeSrgbFast(r, thresholds, lowerBoundLut),
            QuantizeSrgbFast(g, thresholds, lowerBoundLut),
            QuantizeSrgbFast(b, thresholds, lowerBoundLut));
    }

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static float SanitizeChannel(float value)
    {
        if (float.IsNaN(value) || value <= 0f) return 0f;
        if (float.IsPositiveInfinity(value)) return 65504f;
        return value;
    }

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static byte QuantizeSrgbExact(float linear)
    {
        var srgb = LinearToSrgb(linear);
        return (byte)Math.Clamp((int)(srgb * 255f + 0.5f), 0, 255);
    }

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static byte QuantizeSrgbFast(float linear, float[] thresholds, byte[] lowerBoundLut)
    {
        if (float.IsNaN(linear) || linear <= 0f) return 0;
        if (linear >= 1f) return 255;
        if (linear <= 0.0031308f)
            return (byte)Math.Clamp((int)((linear * 12.92f) * 255f + 0.5f), 0, 255);

        var idx = Math.Clamp((int)(linear * 4095f), 0, 4095);
        int q = lowerBoundLut[idx];
        while (q < 255 && linear >= thresholds[q])
            q++;
        while (q > 0 && linear < thresholds[q - 1])
            q--;
        return (byte)q;
    }

    private static float ClampKnee(float knee)
    {
        if (!float.IsFinite(knee)) return DefaultKnee;
        // 上限 1：拐点在 SDR 白处即不压缩（SdrPassthroughKnee），超出的像素按最大分量等比缩回白色。
        return Math.Clamp(knee, 0.01f, SdrPassthroughKnee);
    }

    private static void ValidateDimensions(int width, int height)
    {
        if (width <= 0) throw new ArgumentOutOfRangeException(nameof(width));
        if (height <= 0) throw new ArgumentOutOfRangeException(nameof(height));
    }

    /// <summary>按需惰性初始化精确 sRGB 量化阈值表与 4096 下界 LUT。</summary>
    private static class SrgbQuantizeTables
    {
        public static readonly float[] Thresholds;
        public static readonly byte[] LowerBoundLut;

        static SrgbQuantizeTables()
        {
            var thresholds = new float[255];
            for (var q = 0; q < 255; q++)
            {
                var y = (q + 0.5f) / 255f;
                var candidate = y <= 0.04045f
                    ? y / 12.92f
                    : MathF.Pow((y + 0.055f) / 1.055f, 2.4f);
                candidate = Math.Clamp(candidate, 0f, 1f);
                var target = (byte)(q + 1);
                while (candidate < 1f && QuantizeSrgbExact(candidate) < target)
                    candidate = MathF.BitIncrement(candidate);
                while (candidate > 0f && QuantizeSrgbExact(MathF.BitDecrement(candidate)) >= target)
                    candidate = MathF.BitDecrement(candidate);
                thresholds[q] = candidate;
            }

            var lowerBoundLut = new byte[4096];
            for (var idx = 0; idx < 4096; idx++)
            {
                var x = MathF.BitDecrement(MathF.BitDecrement(idx / 4095f));
                lowerBoundLut[idx] = QuantizeSrgbExact(MathF.Max(0f, x));
            }

            Thresholds = thresholds;
            LowerBoundLut = lowerBoundLut;
        }
    }

    /// <summary>按需惰性初始化 64K IEEE-754 binary16 → 8-bit sRGB 直查表（invSdrScale == 1f 且处于线性段内）。</summary>
    private static class HalfToSrgbLut
    {
        public static readonly byte[] Table = Build();

        private static byte[] Build()
        {
            var table = new byte[65_536];
            for (var bits = 0; bits < 65_536; bits++)
            {
                var linear = SanitizeChannel((float)BitConverter.UInt16BitsToHalf((ushort)bits));
                table[bits] = QuantizeSrgbExact(linear);
            }
            return table;
        }
    }
}
