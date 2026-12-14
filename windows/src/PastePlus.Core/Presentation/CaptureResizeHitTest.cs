namespace PastePlus.Core.Presentation;

/// <summary>
/// 选区 8 方向缩放边界命中与角点优先级判定（坐标为 DIP，原点在屏幕左上角）。
/// 与 mac 端 ScreenshotSelectionResize 保持一致：角点优先、贴近屏幕物理边缘时放宽内侧命中容差。
/// </summary>
public static class CaptureResizeHitTest
{
    public const int Left = 1;
    public const int Right = 2;
    public const int Top = 4;
    public const int Bottom = 8;
    public const int TopLeft = Left | Top;
    public const int TopRight = Right | Top;
    public const int BottomLeft = Left | Bottom;
    public const int BottomRight = Right | Bottom;

    public static int HitTest(
        double x,
        double y,
        double left,
        double top,
        double right,
        double bottom,
        double screenWidth,
        double screenHeight,
        double edgeTolerance = 8,
        double cornerTolerance = 11,
        double screenEdgeTolerance = 12)
    {
        if (right < left) (left, right) = (right, left);
        if (bottom < top) (top, bottom) = (bottom, top);

        var leftTol = left <= 2 ? screenEdgeTolerance : edgeTolerance;
        var rightTol = screenWidth - right <= 2 ? screenEdgeTolerance : edgeTolerance;
        var topTol = top <= 2 ? screenEdgeTolerance : edgeTolerance;
        var bottomTol = screenHeight - bottom <= 2 ? screenEdgeTolerance : edgeTolerance;

        var corners = new (int Edges, double X, double Y, double TolX, double TolY)[]
        {
            (TopLeft, left, top, Math.Max(cornerTolerance, leftTol), Math.Max(cornerTolerance, topTol)),
            (TopRight, right, top, Math.Max(cornerTolerance, rightTol), Math.Max(cornerTolerance, topTol)),
            (BottomLeft, left, bottom, Math.Max(cornerTolerance, leftTol), Math.Max(cornerTolerance, bottomTol)),
            (BottomRight, right, bottom, Math.Max(cornerTolerance, rightTol), Math.Max(cornerTolerance, bottomTol)),
        };

        var bestCorner = 0;
        var bestCornerDist = double.MaxValue;
        foreach (var corner in corners)
        {
            var dx = Math.Abs(x - corner.X);
            var dy = Math.Abs(y - corner.Y);
            if (dx <= corner.TolX && dy <= corner.TolY)
            {
                var dist = Math.Sqrt(dx * dx + dy * dy);
                if (dist < bestCornerDist)
                {
                    bestCornerDist = dist;
                    bestCorner = corner.Edges;
                }
            }
        }
        if (bestCorner != 0) return bestCorner;

        if (x < left - leftTol || x > right + rightTol || y < top - topTol || y > bottom + bottomTol)
            return 0;

        var edges = new (int Edge, double Dist, double Tol)[]
        {
            (Top, Math.Abs(y - top), topTol),
            (Bottom, Math.Abs(y - bottom), bottomTol),
            (Left, Math.Abs(x - left), leftTol),
            (Right, Math.Abs(x - right), rightTol),
        };

        var bestEdge = 0;
        var bestEdgeDist = double.MaxValue;
        foreach (var edge in edges)
        {
            if (edge.Dist <= edge.Tol && edge.Dist < bestEdgeDist)
            {
                bestEdgeDist = edge.Dist;
                bestEdge = edge.Edge;
            }
        }
        return bestEdge;
    }

    /// <summary>把边掩码映射到 8 个拖拽圆点的索引（0=左上顺时针到 7=左中）。</summary>
    public static int HandleIndex(int edges) => edges switch
    {
        TopLeft => 0,
        Top => 1,
        TopRight => 2,
        Right => 3,
        BottomRight => 4,
        Bottom => 5,
        BottomLeft => 6,
        Left => 7,
        _ => -1,
    };
}
