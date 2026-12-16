using System.Runtime.InteropServices;
using PastePlus.Core.Presentation;

namespace PastePlus.Tests;

public class HdrToneMapperTests
{
    private static float SrgbToLinear(byte srgbByte)
    {
        var s = srgbByte / 255f;
        return s <= 0.04045f
            ? s / 12.92f
            : MathF.Pow((s + 0.055f) / 1.055f, 2.4f);
    }

    [Theory]
    [InlineData(80.0)]
    [InlineData(200.0)]
    [InlineData(400.0)]
    public void SdrBandIsPreservedOneToOneAcrossWhiteLevels(double sdrWhiteLevelNits)
    {
        var sdrScale = (float)(sdrWhiteLevelNits / 80.0);
        // sRGB 220 对应线性 ~0.716，位于 [0, DefaultKnee(0.80)] 1:1 线性段内。
        byte[] srgbSamples = [0, 1, 10, 32, 64, 128, 180, 220];

        foreach (var expected in srgbSamples)
        {
            var linear = SrgbToLinear(expected);
            Assert.True(linear <= HdrToneMapper.DefaultKnee);

            var scRgb = linear * sdrScale;
            var (r, g, b) = HdrToneMapper.ToneMapPixel(scRgb, scRgb * 0.5f, 0f, sdrWhiteLevelNits);

            Assert.Equal(expected, r);
            Assert.Equal(0, b);

            var expectedHalfG = (byte)Math.Clamp((int)(HdrToneMapper.LinearToSrgb(linear * 0.5f) * 255f + 0.5f), 0, 255);
            Assert.Equal(expectedHalfG, g);
        }

        // 验证 RGBA16F (Half) 批量转换在 80 / 200 / 400 nits 下与期望 sRGB 一致（允许 Half 量化 ±1）。
        var halfPixels = new Half[srgbSamples.Length * 4];
        for (var i = 0; i < srgbSamples.Length; i++)
        {
            var scRgb = SrgbToLinear(srgbSamples[i]) * sdrScale;
            halfPixels[i * 4] = (Half)scRgb;
            halfPixels[i * 4 + 1] = (Half)scRgb;
            halfPixels[i * 4 + 2] = (Half)scRgb;
            halfPixels[i * 4 + 3] = (Half)1.0f;
        }

        var bgra = new byte[srgbSamples.Length * 4];
        HdrToneMapper.ConvertRgba16FToBgra8(halfPixels, bgra, srgbSamples.Length, 1, sdrWhiteLevelNits);

        for (var i = 0; i < srgbSamples.Length; i++)
        {
            var offset = i * 4;
            Assert.InRange(Math.Abs(bgra[offset] - srgbSamples[i]), 0, 1);
            Assert.Equal(bgra[offset], bgra[offset + 1]);
            Assert.Equal(bgra[offset], bgra[offset + 2]);
            Assert.Equal(255, bgra[offset + 3]);
        }
    }

    [Theory]
    [InlineData(80.0)]
    [InlineData(200.0)]
    public void HdrHighlightsCompressSmoothlyWithoutHardClipping(double sdrWhiteLevelNits)
    {
        var sdrScale = (float)(sdrWhiteLevelNits / 80.0);
        // 从 0.8x（SDR knee）、1.0x（SDR 白）、2.0x、1000 nits（12.5*80）、2000 nits 到 4000 nits。
        float[] nitsLevels =
        [
            (float)(0.8 * sdrWhiteLevelNits),
            (float)sdrWhiteLevelNits,
            (float)(2.0 * sdrWhiteLevelNits),
            1000f,
            2000f,
            4000f,
        ];

        var previous = (byte)0;
        for (var i = 0; i < nitsLevels.Length; i++)
        {
            var scRgb = nitsLevels[i] / 80f;
            Assert.True(scRgb / sdrScale >= HdrToneMapper.DefaultKnee - 1e-5f);

            var (r, g, b) = HdrToneMapper.ToneMapPixel(scRgb, scRgb, scRgb, sdrWhiteLevelNits);
            Assert.Equal(r, g);
            Assert.Equal(g, b);
            Assert.True(r >= previous, $"Tone curve must be monotonic at index {i}: {r} < {previous}");

            // SDR 白（1.0x）与 2.0x 不应提前硬裁切到 255，保留高光层次。
            if (i <= 2)
                Assert.True(r < 255, $"Level {nitsLevels[i]} nits clipped prematurely to {r}");

            previous = r;
        }

        // 1000 nits 明显亮于 SDR 白，且 2000 nits 不低于 1000 nits。
        var sdrWhite = HdrToneMapper.ToneMapPixel(sdrScale, sdrScale, sdrScale, sdrWhiteLevelNits).R;
        var peak1000 = HdrToneMapper.ToneMapPixel(1000f / 80f, 1000f / 80f, 1000f / 80f, sdrWhiteLevelNits).R;
        var peak2000 = HdrToneMapper.ToneMapPixel(2000f / 80f, 2000f / 80f, 2000f / 80f, sdrWhiteLevelNits).R;
        Assert.True(peak1000 > sdrWhite);
        Assert.True(peak2000 >= peak1000);
    }

    [Fact]
    public void HueAndChannelRatiosArePreservedInHdrHighlights()
    {
        // 饱和 HDR 橙色 (4.0, 2.0, 0.0) 与品红 (6.0, 1.5, 3.0) 在 200 nits SDR 白电平下做压缩。
        var (orangeR, orangeG, orangeB) = HdrToneMapper.ToneMapPixel(4.0f * 2.5f, 2.0f * 2.5f, 0f, 200.0);
        Assert.Equal(0, orangeB);
        Assert.True(orangeR > orangeG);
        var orangeRatio = SrgbToLinear(orangeG) / SrgbToLinear(orangeR);
        Assert.InRange(orangeRatio, 0.48f, 0.52f);

        var (magentaR, magentaG, magentaB) = HdrToneMapper.ToneMapPixel(6.0f * 2.5f, 1.5f * 2.5f, 3.0f * 2.5f, 200.0);
        Assert.True(magentaR > magentaB);
        Assert.True(magentaB > magentaG);
        var bOverR = SrgbToLinear(magentaB) / SrgbToLinear(magentaR);
        var gOverR = SrgbToLinear(magentaG) / SrgbToLinear(magentaR);
        Assert.InRange(bOverR, 0.48f, 0.52f);
        Assert.InRange(gOverR, 0.23f, 0.27f);
    }

    [Fact]
    public void BlackZeroNanInfinityAndNegativeChannelsAreSafe()
    {
        Assert.Equal((0, 0, 0), HdrToneMapper.ToneMapPixel(0f, 0f, 0f));
        Assert.Equal((0, 0, 0), HdrToneMapper.ToneMapPixel(-0.25f, -10f, -0.001f));
        Assert.Equal((0, 0, 0), HdrToneMapper.ToneMapPixel(float.NaN, float.NegativeInfinity, -1f));
        Assert.Equal((255, 255, 255), HdrToneMapper.ToneMapPixel(float.PositiveInfinity, float.PositiveInfinity, float.PositiveInfinity));

        // 混合广色域负通道 + 合法正通道：负通道归零，正通道保持准确。
        var mixed = HdrToneMapper.ToneMapPixel(-0.5f, 0.5f, -0.1f, 80.0);
        Assert.Equal(0, mixed.R);
        Assert.Equal((byte)Math.Round(HdrToneMapper.LinearToSrgb(0.5f) * 255f), mixed.G);
        Assert.Equal(0, mixed.B);

        // Half 特殊值批量转换安全。
        Half[] specialHalf =
        [
            Half.NaN, Half.NegativeInfinity, (Half)(-0.5f), Half.NaN,
            Half.PositiveInfinity, (Half)0f, (Half)0.5f, (Half)0f,
        ];
        var outBgra = new byte[8];
        HdrToneMapper.ConvertRgba16FToBgra8(specialHalf, outBgra, 2, 1, double.NaN);
        Assert.Equal(new byte[] { 0, 0, 0, 255 }, outBgra[..4]);
        Assert.Equal(0, outBgra[5]); // G == 0
        Assert.Equal(255, outBgra[6]); // R == 255 (+Inf)
        Assert.Equal(255, outBgra[7]); // A == 255
    }

    [Fact]
    public void ConvertRgba16FToBgra8HandlesStridedBuffersAndUnpaddedFinalRow()
    {
        // 3x2 像素：minSourceStride = 24 字节，sourceStrideBytes = 32 字节；
        // 最后一行故意不加尾部对齐填充（总长 32 + 24 = 56 字节），验证不会越界读取。
        const int width = 3;
        const int height = 2;
        const int sourceStride = 32;
        const int destinationStride = 16;

        var source = new byte[sourceStride + width * 8];
        var row0 = MemoryMarshal.Cast<byte, Half>(source.AsSpan(0, width * 8));
        var row1 = MemoryMarshal.Cast<byte, Half>(source.AsSpan(sourceStride, width * 8));

        // 第 0 行：红、绿、蓝（Alpha 分别为 0、0.5、NaN，输出应统一为 255）
        row0[0] = (Half)0.5f; row0[1] = (Half)0f; row0[2] = (Half)0f; row0[3] = (Half)0f;
        row0[4] = (Half)0f; row0[5] = (Half)0.5f; row0[6] = (Half)0f; row0[7] = (Half)0.5f;
        row0[8] = (Half)0f; row0[9] = (Half)0f; row0[10] = (Half)0.5f; row0[11] = Half.NaN;

        // 第 1 行：黑、白(0.8)、HDR 高光(12.5)
        row1[0] = (Half)0f; row1[1] = (Half)0f; row1[2] = (Half)0f; row1[3] = (Half)1f;
        row1[4] = (Half)0.8f; row1[5] = (Half)0.8f; row1[6] = (Half)0.8f; row1[7] = (Half)1f;
        row1[8] = (Half)12.5f; row1[9] = (Half)12.5f; row1[10] = (Half)12.5f; row1[11] = (Half)1f;

        var destination = new byte[destinationStride * height];
        Array.Fill(destination, (byte)0xAA);

        HdrToneMapper.ConvertRgba16FToBgra8(source, sourceStride, destination, destinationStride, width, height, 80.0);

        var expectedHalfSrgb = (byte)Math.Round(HdrToneMapper.LinearToSrgb(0.5f) * 255f);
        // (0,0) 红 -> BGRA = [0, 0, R, 255]
        Assert.Equal(new byte[] { 0, 0, expectedHalfSrgb, 255 }, destination[0..4]);
        // (1,0) 绿 -> BGRA = [0, G, 0, 255]
        Assert.Equal(new byte[] { 0, expectedHalfSrgb, 0, 255 }, destination[4..8]);
        // (2,0) 蓝 -> BGRA = [B, 0, 0, 255]
        Assert.Equal(new byte[] { expectedHalfSrgb, 0, 0, 255 }, destination[8..12]);
        // 目标步长尾部填充字节未被修改
        Assert.Equal(new byte[] { 0xAA, 0xAA, 0xAA, 0xAA }, destination[12..16]);

        // (0,1) 黑
        Assert.Equal(new byte[] { 0, 0, 0, 255 }, destination[16..20]);
        // (1,1) 0.8 灰
        var expected08 = (byte)Math.Round(HdrToneMapper.LinearToSrgb(0.8f) * 255f);
        Assert.Equal(new byte[] { expected08, expected08, expected08, 255 }, destination[20..24]);
        // (2,1) 12.5 HDR 高光 > 0.8 灰且不透明
        Assert.True(destination[24] > expected08);
        Assert.Equal(255, destination[27]);
    }

    [Fact]
    public void ConvertRgbaFloatToBgra8MatchesPixelToneMapping()
    {
        float[] rgba =
        [
            0.25f * 2.5f, 0.50f * 2.5f, 0.75f * 2.5f, 0.1f,
            5.0f * 2.5f, 2.5f * 2.5f, 0f, 1.0f,
        ];
        var bgra = new byte[8];
        HdrToneMapper.ConvertRgbaFloatToBgra8(rgba, bgra, 2, 1, 200.0);

        var p0 = HdrToneMapper.ToneMapPixel(rgba[0], rgba[1], rgba[2], 200.0);
        var p1 = HdrToneMapper.ToneMapPixel(rgba[4], rgba[5], rgba[6], 200.0);
        Assert.Equal(new byte[] { p0.B, p0.G, p0.R, 255, p1.B, p1.G, p1.R, 255 }, bgra);
    }

    [Fact]
    public void ConvertRgba16FToBgra8ValidatesDimensionsStridesAndBuffers()
    {
        var src = new byte[64];
        var dst = new byte[32];

        Assert.Throws<ArgumentOutOfRangeException>(() => HdrToneMapper.ConvertRgba16FToBgra8(src, 16, dst, 8, 0, 1));
        Assert.Throws<ArgumentOutOfRangeException>(() => HdrToneMapper.ConvertRgba16FToBgra8(src, 16, dst, 8, 1, 0));
        Assert.Throws<ArgumentOutOfRangeException>(() => HdrToneMapper.ConvertRgba16FToBgra8(src, 12, dst, 8, 2, 1));
        Assert.Throws<ArgumentOutOfRangeException>(() => HdrToneMapper.ConvertRgba16FToBgra8(src, 16, dst, 4, 2, 1));
        Assert.Throws<ArgumentException>(() => HdrToneMapper.ConvertRgba16FToBgra8(src.AsSpan(0, 8), 16, dst, 8, 2, 1));
        Assert.Throws<ArgumentException>(() => HdrToneMapper.ConvertRgba16FToBgra8(src, 16, dst.AsSpan(0, 4), 8, 2, 1));
    }

    [Fact]
    public void SrgbOetfMatchesIec61966ReferencePoints()
    {
        Assert.Equal(0f, HdrToneMapper.LinearToSrgb(0f));
        Assert.Equal(1f, HdrToneMapper.LinearToSrgb(1f));
        Assert.InRange(HdrToneMapper.LinearToSrgb(0.002f), 0.002f * 12.92f - 1e-6f, 0.002f * 12.92f + 1e-6f);
        Assert.InRange(HdrToneMapper.LinearToSrgb(0.5f), 0.7353f, 0.7354f);
        // IEC 61966-2-1 分段点 0.0031308 两侧连续
        var below = HdrToneMapper.LinearToSrgb(0.0031308f);
        var above = HdrToneMapper.LinearToSrgb(0.0031309f);
        Assert.InRange(MathF.Abs(above - below), 0f, 0.0001f);
    }

    private static (byte R, byte G, byte B) ReferenceToneMapPixel(
        float rawR,
        float rawG,
        float rawB,
        double sdrWhiteLevelNits = HdrToneMapper.DefaultSdrWhiteLevelNits,
        float knee = HdrToneMapper.DefaultKnee)
    {
        static float Sanitize(float v) =>
            float.IsNaN(v) || v <= 0f ? 0f : float.IsPositiveInfinity(v) ? 65504f : v;

        static byte ExactQuantize(float linear)
        {
            if (float.IsNaN(linear) || linear <= 0f) return 0;
            if (linear >= 1f) return 255;
            var srgb = linear <= 0.0031308f
                ? linear * 12.92f
                : 1.055f * MathF.Pow(linear, 1f / 2.4f) - 0.055f;
            return (byte)Math.Clamp((int)(srgb * 255f + 0.5f), 0, 255);
        }

        var invSdrScale = !double.IsFinite(sdrWhiteLevelNits) || sdrWhiteLevelNits <= 80.0
            ? 1f
            : (float)(1.0 / Math.Max(sdrWhiteLevelNits / 80.0, 1.0));
        var clampedKnee = float.IsFinite(knee) ? Math.Clamp(knee, 0.01f, HdrToneMapper.SdrPassthroughKnee) : HdrToneMapper.DefaultKnee;

        var r = Sanitize(rawR) * invSdrScale;
        var g = Sanitize(rawG) * invSdrScale;
        var b = Sanitize(rawB) * invSdrScale;

        var peak = MathF.Max(r, MathF.Max(g, b));
        if (peak > clampedKnee)
        {
            var headroom = 1f - clampedKnee;
            var excess = peak - clampedKnee;
            var compressedPeak = clampedKnee + headroom * (excess / (excess + headroom));
            var scale = compressedPeak / peak;
            r *= scale;
            g *= scale;
            b *= scale;
        }

        return (ExactQuantize(r), ExactQuantize(g), ExactQuantize(b));
    }

    [Theory]
    [InlineData(80.0)]
    [InlineData(200.0)]
    [InlineData(400.0)]
    public void ExhaustiveAll65536HalfBitPatternsMatchReferenceBitExact(double sdrWhiteLevelNits)
    {
        const int width = 256;
        const int height = 256;
        const int totalPatterns = width * height; // 65,536

        var srcBytes = new byte[totalPatterns * 8];
        var srcU16 = MemoryMarshal.Cast<byte, ushort>(srcBytes.AsSpan());
        for (var bits = 0; bits < totalPatterns; bits++)
        {
            var u = (ushort)bits;
            var baseIdx = bits * 4;
            srcU16[baseIdx] = u;
            srcU16[baseIdx + 1] = u;
            srcU16[baseIdx + 2] = u;
            srcU16[baseIdx + 3] = 0x3C00; // 1.0h
        }

        var dstBgra = new byte[totalPatterns * 4];
        HdrToneMapper.ConvertRgba16FToBgra8(
            srcBytes,
            width * 8,
            dstBgra,
            width * 4,
            width,
            height,
            sdrWhiteLevelNits);

        for (var bits = 0; bits < totalPatterns; bits++)
        {
            var f = (float)BitConverter.UInt16BitsToHalf((ushort)bits);
            var expected = ReferenceToneMapPixel(f, f, f, sdrWhiteLevelNits);
            var off = bits * 4;
            Assert.True(
                dstBgra[off] == expected.B
                && dstBgra[off + 1] == expected.G
                && dstBgra[off + 2] == expected.R
                && dstBgra[off + 3] == 255,
                $"Mismatch at half bits 0x{bits:X4} ({f}) for {sdrWhiteLevelNits} nits: got BGRA=({dstBgra[off]},{dstBgra[off + 1]},{dstBgra[off + 2]},{dstBgra[off + 3]}), expected BGRA=({expected.B},{expected.G},{expected.R},255)");
        }
    }

    [Fact]
    public void LutQuantizationMatchesExactPowAtBoundariesAndCustomKneesBitExact()
    {
        // 覆盖 255 个 sRGB 量化边界点及其 BitDecrement / BitIncrement 邻域，以及分段点 0.0031308 邻域。
        var probeValues = new List<float>
        {
            float.NaN,
            float.NegativeInfinity,
            -1f,
            -0f,
            0f,
            float.Epsilon,
            MathF.BitDecrement(0.0031308f),
            0.0031308f,
            MathF.BitIncrement(0.0031308f),
            MathF.BitDecrement(0.80f),
            0.80f,
            MathF.BitIncrement(0.80f),
            MathF.BitDecrement(1f),
            1f,
            MathF.BitIncrement(1f),
            2.5f,
            12.5f,
            65504f,
            float.PositiveInfinity,
        };

        for (var q = 0; q < 255; q++)
        {
            var y = (q + 0.5f) / 255f;
            var approx = y <= 0.04045f ? y / 12.92f : MathF.Pow((y + 0.055f) / 1.055f, 2.4f);
            probeValues.Add(MathF.BitDecrement(MathF.BitDecrement(approx)));
            probeValues.Add(MathF.BitDecrement(approx));
            probeValues.Add(approx);
            probeValues.Add(MathF.BitIncrement(approx));
            probeValues.Add(MathF.BitIncrement(MathF.BitIncrement(approx)));
        }

        // 额外等步长采样 4097 个点覆盖整个 [0, 1] 区间
        for (var i = 0; i <= 4096; i++)
            probeValues.Add(i / 4096f);

        float[] knees = [0.50f, HdrToneMapper.DefaultKnee, 0.95f, HdrToneMapper.SdrPassthroughKnee, float.NaN, -1f, 2f];
        double[] whiteLevels = [80.0, 200.0, 320.0, double.NaN];

        foreach (var whiteLevel in whiteLevels)
        {
            foreach (var knee in knees)
            {
                foreach (var v in probeValues)
                {
                    var actual = HdrToneMapper.ToneMapPixel(v, v * 0.5f, v * 0.25f, whiteLevel, knee);
                    var expected = ReferenceToneMapPixel(v, v * 0.5f, v * 0.25f, whiteLevel, knee);
                    Assert.Equal(expected, actual);
                }
            }
        }
    }

    [Theory]
    [InlineData(512, 256, 80.0)]
    [InlineData(512, 256, 200.0)]
    [InlineData(1024, 300, 80.0)] // 多波次并行 + 尾部余数行
    public void ParallelLargeStridedRgba16FAndRgbaFloatMatchReferenceBitExact(int width, int height, double sdrWhiteLevelNits)
    {
        var minHalfStride = width * 8;
        var srcHalfStride = minHalfStride + 16;
        var minDstStride = width * 4;
        var dstStride = minDstStride + 12;

        // 尾行故意不带 stride 对齐填充，验证多线程按行块拷贝也不会越界。
        var paddedHalfSrc = new byte[(height - 1) * srcHalfStride + minHalfStride];
        var paddedHalfDst = new byte[(height - 1) * dstStride + minDstStride];
        Array.Fill(paddedHalfDst, (byte)0xA5);

        var packedFloatSrc = new float[width * height * 4];
        var packedFloatDst = new byte[width * height * 4];

        (float R, float G, float B)[] palette =
        [
            (-0.5f, 0f, 0.001f),
            (0.002f, 0.0031308f, 0.004f),
            (0.18f, 0.5f, 0.799f),
            (0.80f, 0.85f, 1.25f),
            (2.4f, 1.2f, 0.6f),
            (12.0f, 6.0f, 3.0f),
            (float.NaN, float.NegativeInfinity, float.PositiveInfinity),
        ];

        for (var row = 0; row < height; row++)
        {
            var halfRow = MemoryMarshal.Cast<byte, Half>(paddedHalfSrc.AsSpan(row * srcHalfStride, minHalfStride));
            var floatRowOffset = row * width * 4;
            for (var col = 0; col < width; col++)
            {
                var sample = palette[(row * 7 + col) % palette.Length];
                var hIdx = col * 4;
                halfRow[hIdx] = (Half)sample.R;
                halfRow[hIdx + 1] = (Half)sample.G;
                halfRow[hIdx + 2] = (Half)sample.B;
                halfRow[hIdx + 3] = (Half)1f;

                var fIdx = floatRowOffset + hIdx;
                packedFloatSrc[fIdx] = sample.R;
                packedFloatSrc[fIdx + 1] = sample.G;
                packedFloatSrc[fIdx + 2] = sample.B;
                packedFloatSrc[fIdx + 3] = 1f;
            }
        }

        HdrToneMapper.ConvertRgba16FToBgra8(
            paddedHalfSrc,
            srcHalfStride,
            paddedHalfDst,
            dstStride,
            width,
            height,
            sdrWhiteLevelNits);

        HdrToneMapper.ConvertRgbaFloatToBgra8(
            packedFloatSrc,
            packedFloatDst,
            width,
            height,
            sdrWhiteLevelNits);

        // 预先缓存调色板对应的期望值，逐像素比对整帧。
        var expectedHalfPalette = new (byte R, byte G, byte B)[palette.Length];
        var expectedFloatPalette = new (byte R, byte G, byte B)[palette.Length];
        for (var i = 0; i < palette.Length; i++)
        {
            var s = palette[i];
            expectedHalfPalette[i] = ReferenceToneMapPixel((float)(Half)s.R, (float)(Half)s.G, (float)(Half)s.B, sdrWhiteLevelNits);
            expectedFloatPalette[i] = ReferenceToneMapPixel(s.R, s.G, s.B, sdrWhiteLevelNits);
        }

        for (var row = 0; row < height; row++)
        {
            var dstRowOffset = row * dstStride;
            var floatDstRowOffset = row * width * 4;
            for (var col = 0; col < width; col++)
            {
                var pIdx = (row * 7 + col) % palette.Length;
                var eh = expectedHalfPalette[pIdx];
                var ef = expectedFloatPalette[pIdx];
                var off = dstRowOffset + col * 4;
                Assert.True(
                    paddedHalfDst[off] == eh.B
                    && paddedHalfDst[off + 1] == eh.G
                    && paddedHalfDst[off + 2] == eh.R
                    && paddedHalfDst[off + 3] == 255,
                    $"Parallel RGBA16F mismatch at ({row},{col})");

                var fOff = floatDstRowOffset + col * 4;
                Assert.True(
                    packedFloatDst[fOff] == ef.B
                    && packedFloatDst[fOff + 1] == ef.G
                    && packedFloatDst[fOff + 2] == ef.R
                    && packedFloatDst[fOff + 3] == 255,
                    $"Parallel RGBA32F mismatch at ({row},{col})");
            }

            // 非尾行目标步长填充区保持 0xA5 未被污染。
            if (row < height - 1)
            {
                for (var pad = minDstStride; pad < dstStride; pad++)
                    Assert.Equal((byte)0xA5, paddedHalfDst[dstRowOffset + pad]);
            }
        }
    }

    // ---- 抓帧只在画面里真有 HDR 高光时才压缩（与 macOS 一致）----

    private static byte[] BuildRgba16FFrame(
        int width,
        int height,
        int strideBytes,
        Half padding,
        Func<int, int, (float R, float G, float B, float A)> pixel)
    {
        var minStride = width * 8;
        var buffer = new byte[(height - 1) * strideBytes + minStride];
        MemoryMarshal.Cast<byte, Half>(buffer.AsSpan()).Fill(padding);
        for (var row = 0; row < height; row++)
        {
            var halves = MemoryMarshal.Cast<byte, Half>(buffer.AsSpan(row * strideBytes, minStride));
            for (var col = 0; col < width; col++)
            {
                var (r, g, b, a) = pixel(row, col);
                halves[col * 4] = (Half)r;
                halves[col * 4 + 1] = (Half)g;
                halves[col * 4 + 2] = (Half)b;
                halves[col * 4 + 3] = (Half)a;
            }
        }
        return buffer;
    }

    private static bool ReferenceIsHighlight(float r, float g, float b, double sdrWhiteLevelNits)
    {
        static float Sanitize(float v) =>
            float.IsNaN(v) || v <= 0f ? 0f : float.IsPositiveInfinity(v) ? 65504f : v;

        var threshold = HdrToneMapper.HighlightThresholdScale / HdrToneMapper.ComputeInverseSdrScale(sdrWhiteLevelNits);
        var luminance = 0.2126f * Sanitize(r) + 0.7152f * Sanitize(g) + 0.0722f * Sanitize(b);
        return luminance > threshold;
    }

    [Theory]
    [InlineData(80.0)]
    [InlineData(200.0)]
    [InlineData(400.0)]
    public void CapturedSdrFrameKeepsWhiteWithoutToneMapping(double sdrWhiteLevelNits)
    {
        // 回归：开着 Windows HDR、画面只有 SDR 内容时，旧实现整帧走拐点压缩，白色被压成 243。
        var scale = (float)(sdrWhiteLevelNits / 80.0);
        Assert.Equal(243, HdrToneMapper.ToneMapPixel(scale, scale, scale, sdrWhiteLevelNits).R);

        // SDR 白、中灰，以及 P3 红 / 绿 / 黄：scRGB 里单个通道超过 SDR 白，但亮度没有，不能算高光。
        (float R, float G, float B)[] samples =
        [
            (1f, 1f, 1f),
            (0.2158605f, 0.2158605f, 0.2158605f),
            (1.2249f, -0.0420f, -0.0197f),
            (-0.2247f, 1.0419f, -0.0786f),
            (1.0002f, 0.9999f, -0.0983f),
        ];
        const int width = 64;
        const int height = 32;
        var stride = width * 8 + 8;
        var frame = BuildRgba16FFrame(width, height, stride, (Half)0f, (row, col) =>
        {
            var s = samples[(row + col) % samples.Length];
            return (s.R * scale, s.G * scale, s.B * scale, 1f);
        });
        var output = new byte[width * height * 4];

        var result = HdrToneMapper.ConvertCapturedFrameToBgra8(frame, stride, output, width * 4, width, height, sdrWhiteLevelNits);

        Assert.False(result.ToneMapped);
        Assert.Equal(0, result.HighlightPixels);
        var passthrough = new byte[output.Length];
        HdrToneMapper.ConvertRgba16FToBgra8(frame, stride, passthrough, width * 4, width, height, sdrWhiteLevelNits, HdrToneMapper.SdrPassthroughKnee);
        Assert.Equal(passthrough, output);
        Assert.Equal(new byte[] { 255, 255, 255, 255 }, output[0..4]);              // SDR 白
        Assert.InRange((int)output[4], 127, 129);                      // sRGB 128 中灰
        Assert.Equal(new byte[] { 0, 0, 255, 255 }, output[8..12]);                 // P3 红（BGRA）
        Assert.Equal(new byte[] { 0, 255, 0, 255 }, output[12..16]);                // P3 绿
        Assert.Equal(new byte[] { 0, 255, 255, 255 }, output[16..20]);              // P3 黄
    }

    [Theory]
    [InlineData(80.0)]
    [InlineData(200.0)]
    public void CapturedFrameWithEnoughHdrHighlightsIsToneMapped(double sdrWhiteLevelNits)
    {
        var scale = (float)(sdrWhiteLevelNits / 80.0);
        const int width = 64;
        const int height = 32;
        // 左上 8×8 是 3 倍 SDR 白的高光（64 px，占整帧 3.1%），其余是 SDR 白。
        var frame = BuildRgba16FFrame(width, height, width * 8, (Half)0f, (row, col) =>
            row < 8 && col < 8 ? (3f * scale, 3f * scale, 3f * scale, 1f) : (scale, scale, scale, 1f));
        var output = new byte[width * height * 4];

        var result = HdrToneMapper.ConvertCapturedFrameToBgra8(frame, width * 8, output, width * 4, width, height, sdrWhiteLevelNits);

        Assert.True(result.ToneMapped);
        Assert.Equal(64, result.HighlightPixels);
        var toneMapped = new byte[output.Length];
        HdrToneMapper.ConvertRgba16FToBgra8(frame, width * 8, toneMapped, width * 4, width, height, sdrWhiteLevelNits);
        Assert.Equal(toneMapped, output);
        // 有 HDR 内容时整帧压缩，SDR 白随之变暗（设置说明写明“整张图会略暗”）。
        Assert.Equal(243, output[(height - 1) * width * 4]);
        Assert.True(output[0] > 243);
    }

    [Fact]
    public void StrayHighlightsAreClippedInsteadOfDimmingTheFrame()
    {
        const int width = 200;
        const int height = 100; // 20,000 px：至少 20 个高光像素才压缩
        var frame = BuildRgba16FFrame(width, height, width * 8, (Half)0f, (row, col) =>
            row == 50 && col < 19 ? (4f, 4f, 4f, 1f) : (1f, 1f, 1f, 1f));
        var output = new byte[width * height * 4];

        var result = HdrToneMapper.ConvertCapturedFrameToBgra8(frame, width * 8, output, width * 4, width, height);

        Assert.False(result.ToneMapped);
        Assert.Equal(19, result.HighlightPixels);
        Assert.Equal(new byte[] { 255, 255, 255, 255 }, output[0..4]);
        Assert.Equal(new byte[] { 255, 255, 255, 255 }, output[(50 * width * 4)..((50 * width + 1) * 4)]);
    }

    [Fact]
    public void HighlightCountIgnoresAlphaPaddingNanAndNegativeChannels()
    {
        // 奇数宽度同时走两像素一组的向量路径和单像素尾部；行尾填充区写满高光值，不能被计入。
        (float R, float G, float B, float A)[] firstRow =
        [
            (1f, 1f, 1f, 8f),                      // 只有 Alpha 超阈值
            (float.NaN, -4f, 0.5f, 1f),            // NaN 与负值
            (1.02f, 1.02f, 1.02f, 1f),             // 高光
            (float.PositiveInfinity, 0f, 0f, 1f),  // +Inf 按 65504 计亮度，算高光
            (4f, 0f, 0f, 1f),                      // 饱和红，亮度仍低于 SDR 白
        ];
        const int width = 5;
        const int height = 3;
        var stride = width * 8 + 6;
        var frame = BuildRgba16FFrame(width, height, stride, (Half)3f, (row, col) =>
            row == 0 ? firstRow[col]
            : row == 2 && col == width - 1 ? (2f, 2f, 2f, 1f)
            : (0.5f, 0.5f, 0.5f, 1f));

        Assert.Equal(3, HdrToneMapper.CountHighlightPixelsRgba16F(frame, stride, width, height));
        Assert.Throws<ArgumentOutOfRangeException>(() => HdrToneMapper.CountHighlightPixelsRgba16F(frame, width * 8 - 2, width, height));
        Assert.Throws<ArgumentException>(() => HdrToneMapper.CountHighlightPixelsRgba16F(frame, stride, width, height + 1));
    }

    [Theory]
    [InlineData(80.0)]
    [InlineData(200.0)]
    [InlineData(400.0)]
    public void HighlightCountMatchesLuminanceReference(double sdrWhiteLevelNits)
    {
        const int width = 257;
        const int height = 67;
        var stride = width * 8 + 10;
        var random = new Random(20261215);
        var scale = (float)(sdrWhiteLevelNits / 80.0);
        float Channel()
        {
            var roll = random.Next(100);
            if (roll == 0) return float.NaN;
            if (roll == 1) return float.PositiveInfinity;
            if (roll < 70) return (float)(random.NextDouble() * 1.05) * scale;
            return (float)(random.NextDouble() * 4.5 - 0.5) * scale;
        }

        var expected = 0L;
        var frame = BuildRgba16FFrame(width, height, stride, (Half)(5f * scale), (_, _) =>
        {
            var (r, g, b) = ((float)(Half)Channel(), (float)(Half)Channel(), (float)(Half)Channel());
            if (ReferenceIsHighlight(r, g, b, sdrWhiteLevelNits))
                expected++;
            return (r, g, b, 1f);
        });

        Assert.True(expected > 0);
        Assert.Equal(expected, HdrToneMapper.CountHighlightPixelsRgba16F(frame, stride, width, height, sdrWhiteLevelNits));
    }

    [Fact]
    public void ToneMappingNeedsHighlightsOnAtLeastOneThousandthOfTheFrame()
    {
        Assert.False(HdrToneMapper.ShouldToneMap(8294, 3840, 2160));
        Assert.True(HdrToneMapper.ShouldToneMap(8295, 3840, 2160));
        Assert.True(HdrToneMapper.ShouldToneMap(1, 10, 10));
        Assert.False(HdrToneMapper.ShouldToneMap(0, 10, 10));
        Assert.False(HdrToneMapper.ShouldToneMap(5, 0, 10));
    }
}
