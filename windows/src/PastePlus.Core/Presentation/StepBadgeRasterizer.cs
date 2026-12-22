namespace PastePlus.Core.Presentation;

/// <summary>
/// 不依赖界面框架绘制编号圆标，供后台标注图片使用（截图窗口里的圆标由 WinUI 文字渲染，需要可视树）。
/// 数字用圆头笔画描出，抗锯齿按点到笔画的距离计算。
/// </summary>
public static class StepBadgeRasterizer
{
    // 每个数字是若干条折线，坐标在宽 0.62、高 1 的框里。
    private static readonly (double X, double Y)[][][] Digits =
    [
        [Arc(0.31, 0.5, 0.31, 0.5, 0, 360)],
        [[(0.10, 0.20), (0.36, 0), (0.36, 1)]],
        [[.. Arc(0.31, 0.29, 0.29, 0.29, 190, 400), (0.02, 1), (0.62, 1)]],
        [Arc(0.29, 0.26, 0.27, 0.26, 200, 450), Arc(0.29, 0.75, 0.31, 0.25, 270, 520)],
        [[(0.48, 1), (0.48, 0), (0, 0.70), (0.62, 0.70)]],
        [[(0.56, 0), (0.10, 0), (0.06, 0.45), .. Arc(0.29, 0.68, 0.31, 0.32, 230, 510)]],
        [[(0.50, 0), (0.10, 0.45)], Arc(0.31, 0.69, 0.31, 0.31, 0, 360)],
        [[(0, 0), (0.62, 0), (0.22, 1)]],
        [Arc(0.31, 0.24, 0.26, 0.24, 0, 360), Arc(0.31, 0.74, 0.31, 0.26, 0, 360)],
        [Arc(0.31, 0.31, 0.31, 0.31, 0, 360), [(0.52, 0.55), (0.12, 1)]],
    ];

    private static (double X, double Y)[] Arc(double centerX, double centerY, double radiusX, double radiusY, double from, double to)
    {
        var steps = (int)Math.Ceiling(Math.Abs(to - from) / 15);
        return [.. Enumerable.Range(0, steps + 1).Select(step =>
        {
            var angle = (from + (to - from) * step / steps) * Math.PI / 180;
            return (centerX + Math.Cos(angle) * radiusX, centerY + Math.Sin(angle) * radiusY);
        })];
    }

    public static void Draw(byte[] pixels, int width, int height, CaptureAnnotation annotation)
    {
        ArgumentNullException.ThrowIfNull(pixels);
        ArgumentNullException.ThrowIfNull(annotation);
        var radius = annotation.StepStampRadius();
        double centerX = annotation.Start.X * width, centerY = annotation.Start.Y * height;
        var text = Math.Clamp(annotation.SequenceNumber ?? 1, 0, 999).ToString(System.Globalization.CultureInfo.InvariantCulture);
        var digitHeight = radius * (text.Length switch { 1 => 0.95, 2 => 0.80, _ => 0.62 });
        var advance = digitHeight * 0.86;
        var stroke = Math.Max(0.8, digitHeight * 0.085);
        var left = centerX - (advance * (text.Length - 1) + digitHeight * 0.62) / 2;
        var segments = new List<(double X1, double Y1, double X2, double Y2)>();
        for (var index = 0; index < text.Length; index++)
            foreach (var line in Digits[text[index] - '0'])
                for (var point = 1; point < line.Length; point++)
                    segments.Add((left + index * advance + line[point - 1].X * digitHeight, centerY - digitHeight / 2 + line[point - 1].Y * digitHeight,
                        left + index * advance + line[point].X * digitHeight, centerY - digitHeight / 2 + line[point].Y * digitHeight));

        byte red = (byte)(annotation.Color >> 16), green = (byte)(annotation.Color >> 8), blue = (byte)annotation.Color;
        var dark = (0.299 * red + 0.587 * green + 0.114 * blue) / 255 > 0.7;
        var ink = dark ? (byte)0 : (byte)255;
        var ring = Math.Max(1.5, radius * 0.08);
        for (var y = Math.Max(0, (int)Math.Floor(centerY - radius - 1)); y < Math.Min(height, centerY + radius + 1); y++)
        {
            for (var x = Math.Max(0, (int)Math.Floor(centerX - radius - 1)); x < Math.Min(width, centerX + radius + 1); x++)
            {
                double px = x + 0.5, py = y + 0.5;
                var distance = Math.Sqrt((px - centerX) * (px - centerX) + (py - centerY) * (py - centerY));
                var coverage = Math.Clamp(radius - distance + 0.5, 0, 1);
                if (coverage <= 0) continue;
                var mark = Math.Clamp(distance - (radius - ring) + 0.5, 0, 1) * 0.9;
                foreach (var (x1, y1, x2, y2) in segments) mark = Math.Max(mark, Math.Clamp(stroke - Distance(px, py, x1, y1, x2, y2) + 0.5, 0, 1));
                var offset = (y * width + x) * 4;
                pixels[offset] = Blend(pixels[offset], blue, ink, mark, coverage);
                pixels[offset + 1] = Blend(pixels[offset + 1], green, ink, mark, coverage);
                pixels[offset + 2] = Blend(pixels[offset + 2], red, ink, mark, coverage);
            }
        }
    }

    private static byte Blend(byte background, byte fill, byte ink, double mark, double coverage) =>
        (byte)Math.Round(background + (fill + (ink - fill) * mark - background) * coverage);

    private static double Distance(double x, double y, double x1, double y1, double x2, double y2)
    {
        double dx = x2 - x1, dy = y2 - y1, length = dx * dx + dy * dy;
        var position = length == 0 ? 0 : Math.Clamp(((x - x1) * dx + (y - y1) * dy) / length, 0, 1);
        double nearestX = x1 + dx * position - x, nearestY = y1 + dy * position - y;
        return Math.Sqrt(nearestX * nearestX + nearestY * nearestY);
    }
}
