namespace PastePlus.Core.Services;

/// <summary>
/// 目标分页纵横比：用于长截图/长网页智能分页导出。
/// </summary>
public enum LongImagePageAspectRatio
{
    ThreeByFour,
    FourByFive,
    NineBySixteen,
    A4Portrait,
    OneByOne,
}

public static class LongImagePageAspectRatioExtensions
{
    public static string ShortLabel(this LongImagePageAspectRatio aspect) => aspect switch
    {
        LongImagePageAspectRatio.ThreeByFour => "3:4",
        LongImagePageAspectRatio.FourByFive => "4:5",
        LongImagePageAspectRatio.NineBySixteen => "9:16",
        LongImagePageAspectRatio.A4Portrait => "A4",
        LongImagePageAspectRatio.OneByOne => "1:1",
        _ => "3:4",
    };

    public static string Title(this LongImagePageAspectRatio aspect) => aspect switch
    {
        LongImagePageAspectRatio.ThreeByFour => L("3:4 社交卡片", "3:4 Social"),
        LongImagePageAspectRatio.FourByFive => L("4:5 长卡片", "4:5 Portrait"),
        LongImagePageAspectRatio.NineBySixteen => L("9:16 手机屏", "9:16 Mobile"),
        LongImagePageAspectRatio.A4Portrait => L("A4 文档", "A4 Doc"),
        LongImagePageAspectRatio.OneByOne => L("1:1 方图", "1:1 Square"),
        _ => aspect.ShortLabel(),
    };

    public static int HeightForWidth(this LongImagePageAspectRatio aspect, int width)
    {
        var clampedWidth = Math.Max(1, width);
        var ratio = aspect switch
        {
            LongImagePageAspectRatio.ThreeByFour => 4.0 / 3.0,
            LongImagePageAspectRatio.FourByFive => 5.0 / 4.0,
            LongImagePageAspectRatio.NineBySixteen => 16.0 / 9.0,
            LongImagePageAspectRatio.A4Portrait => 1.41421356,
            LongImagePageAspectRatio.OneByOne => 1.0,
            _ => 4.0 / 3.0,
        };
        return Math.Max(1, (int)Math.Min(int.MaxValue, Math.Round(clampedWidth * ratio, MidpointRounding.AwayFromZero)));
    }
}

/// <summary>
/// 长图分页切片（像素坐标系，原点在左上角，覆盖 [StartY, EndY)）。
/// </summary>
public readonly record struct LongImagePageSlice(int Index, int StartY, int Height)
{
    public int PageNumber => Index + 1;
    public int EndY => StartY + Math.Max(0, Height);
}

/// <summary>
/// 纯核心长图智能分页规划器（与 macOS LongImagePagePlanner 严格对齐）。
/// 优先在空白行谷底切分，避免把文字行拦腰截断。
/// </summary>
public static class LongImagePagePlanner
{
    /// <summary>
    /// 计算每行像素能量（0...1），兼容 RGBA8 与 BGRA8 像素布局。
    /// </summary>
    public static double[] ComputeRowEnergyProfile(
        ReadOnlySpan<byte> pixels,
        int width,
        int height,
        int bytesPerRow)
    {
        if (width <= 0 || height <= 0 || bytesPerRow <= 0 || (long)bytesPerRow < (long)width * 4)
            return [];

        long requiredBytes = (long)(height - 1) * bytesPerRow + (long)width * 4;
        if (pixels.Length < requiredBytes)
            return [];

        int sampleStride = Math.Max(1, width / 256);
        var rawEnergies = new double[height];
        int sampleCapacity = (width + sampleStride - 1) / sampleStride;
        var prevLuma = new double[sampleCapacity];
        var currLuma = new double[sampleCapacity];
        int prevCount = 0;

        const double Inv255Quarter = 0.25 / 255.0;

        for (int y = 0; y < height; y++)
        {
            int rowBase = y * bytesPerRow;
            double rowMin = 1.0;
            double rowMax = 0.0;
            double horizDiffSum = 0.0;
            int horizSamples = 0;
            double vertDiffSum = 0.0;
            int vertSamples = 0;
            double prevX = 0.0;
            bool hasPrevX = false;
            int colIndex = 0;

            for (int x = 0; x < width; x += sampleStride)
            {
                int idx = rowBase + x * 4;
                double luma = (pixels[idx] + 2.0 * pixels[idx + 1] + pixels[idx + 2]) * Inv255Quarter;
                currLuma[colIndex] = luma;
                if (luma < rowMin) rowMin = luma;
                if (luma > rowMax) rowMax = luma;

                if (hasPrevX)
                {
                    horizDiffSum += Math.Abs(luma - prevX);
                    horizSamples++;
                }
                prevX = luma;
                hasPrevX = true;

                if (y > 0 && colIndex < prevCount)
                {
                    vertDiffSum += Math.Abs(luma - prevLuma[colIndex]);
                    vertSamples++;
                }

                colIndex++;
            }

            double meanHoriz = horizSamples > 0 ? horizDiffSum / horizSamples : 0.0;
            double meanVert = vertSamples > 0 ? vertDiffSum / vertSamples : 0.0;
            double rowRange = Math.Max(0.0, rowMax - rowMin);
            rawEnergies[y] = meanHoriz + 0.5 * meanVert + 0.35 * rowRange;

            (prevLuma, currLuma) = (currLuma, prevLuma);
            prevCount = colIndex;
        }

        var smoothed = new double[height];
        double maxEnergy = 0.0;
        for (int y = 0; y < height; y++)
        {
            double prev = rawEnergies[Math.Max(0, y - 1)];
            double curr = rawEnergies[y];
            double next = rawEnergies[Math.Min(height - 1, y + 1)];
            double val = (prev + 2.0 * curr + next) * 0.25;
            smoothed[y] = val;
            if (val > maxEnergy) maxEnergy = val;
        }

        if (maxEnergy <= 1e-9)
        {
            Array.Fill(smoothed, 0.0);
            return smoothed;
        }

        for (int y = 0; y < height; y++)
            smoothed[y] = Math.Clamp(smoothed[y] / maxEnergy, 0.0, 1.0);

        return smoothed;
    }

    public static IReadOnlyList<LongImagePageSlice> PlanPages(
        int imageWidth,
        int imageHeight,
        IReadOnlyList<double> rowEnergies,
        LongImagePageAspectRatio aspect = LongImagePageAspectRatio.ThreeByFour,
        double searchWindowFraction = 0.18,
        double minimumSliceHeightFraction = 0.35)
    {
        if (imageWidth <= 0 || imageHeight <= 0)
            return [];

        int targetH = Math.Max(64, aspect.HeightForWidth(imageWidth));
        if (imageHeight <= Math.Round(targetH * 1.12, MidpointRounding.AwayFromZero))
            return [new LongImagePageSlice(0, 0, imageHeight)];

        double windowFraction = Math.Clamp(double.IsFinite(searchWindowFraction) ? searchWindowFraction : 0.18, 0.02, 0.45);
        double minSliceFraction = Math.Clamp(double.IsFinite(minimumSliceHeightFraction) ? minimumSliceHeightFraction : 0.35, 0.15, 0.85);
        int searchRadius = Math.Max(8, (int)Math.Min(int.MaxValue, Math.Round(targetH * windowFraction, MidpointRounding.AwayFromZero)));
        int minSlice = Math.Min(targetH, Math.Max(32, (int)Math.Min(int.MaxValue, Math.Round(targetH * minSliceFraction, MidpointRounding.AwayFromZero))));

        var slices = new List<LongImagePageSlice>();
        int currentY = 0;
        int pageIndex = 0;

        while (currentY < imageHeight)
        {
            int remaining = imageHeight - currentY;
            if (remaining <= Math.Round(targetH * (1.0 + windowFraction), MidpointRounding.AwayFromZero) || remaining <= minSlice)
            {
                slices.Add(new LongImagePageSlice(pageIndex, currentY, remaining));
                break;
            }

            int nominalCut = (int)Math.Min(int.MaxValue, (long)currentY + targetH);
            int minCut = (int)Math.Min(int.MaxValue, Math.Max((long)currentY + minSlice, (long)nominalCut - searchRadius));
            int maxRemaining = Math.Max(minSlice, remaining);
            int maxCutByTail = imageHeight - Math.Min(minSlice, maxRemaining);
            int maxCut = (int)Math.Min(maxCutByTail, (long)nominalCut + searchRadius);

            int cutY;
            if (maxCut <= minCut)
            {
                cutY = Math.Min(Math.Max(nominalCut, currentY + 1), imageHeight - 1);
            }
            else
            {
                int bestY = Math.Clamp(nominalCut, minCut, maxCut);
                double bestScore = double.MaxValue;
                double radiusDenom = Math.Max(1, searchRadius);

                for (int y = minCut; y <= maxCut; y++)
                {
                    double energy = LocalBandEnergy(rowEnergies, y, imageHeight);
                    double distancePenalty = 0.015 * Math.Abs(y - nominalCut) / radiusDenom;
                    double score = energy + distancePenalty;
                    if (double.IsFinite(score) && score < bestScore)
                    {
                        bestScore = score;
                        bestY = y;
                    }
                }
                cutY = bestY;
            }

            int sliceHeight = cutY - currentY;
            if (sliceHeight <= 0)
            {
                slices.Add(new LongImagePageSlice(pageIndex, currentY, remaining));
                break;
            }

            slices.Add(new LongImagePageSlice(pageIndex, currentY, sliceHeight));
            currentY = cutY;
            pageIndex++;
        }

        return slices;
    }

    private static double LocalBandEnergy(IReadOnlyList<double> rowEnergies, int row, int totalHeight)
    {
        if (rowEnergies.Count != totalHeight || totalHeight == 0)
            return 0.0;

        int low = Math.Max(0, row - 2);
        int high = Math.Min(totalHeight - 1, row + 2);
        double sum = 0.0;
        int count = 0;
        for (int i = low; i <= high; i++)
        {
            double sample = rowEnergies[i];
            if (double.IsFinite(sample))
            {
                sum += sample;
                count++;
            }
        }
        return count > 0 ? sum / count : 0.0;
    }
}
