namespace PastePlus.Core.Presentation;

public enum CaptureTool { Select, Line, Rectangle, Arrow, Text, Pen, Mosaic, StepStamp, Ellipse, Highlighter, Eraser }

public enum HighlighterStyle { Freehand, Rectangle }

public enum EraserMode { Vector, RestoreMask }

/// <summary>标注坐标相对选区归一化，缩放预览与原始像素导出共用同一份数据。</summary>
public readonly record struct CapturePoint(double X, double Y)
{
    public static CapturePoint Inside(double x, double y, double width, double height) =>
        new(Math.Clamp(x / width, 0, 1), Math.Clamp(y / height, 0, 1));
}

public sealed record CaptureAnnotation(CaptureTool Tool, CapturePoint Start, CapturePoint End, uint Color, double Size, string Text = "", int? SequenceNumber = null, double CornerRadius = 0)
{
    public const double DefaultHighlighterOpacity = 0.38;
    public const double MinHighlighterOpacity = 0.2;
    public const double MaxHighlighterOpacity = 0.7;

    public CapturePoint[] Points { get; init; } = [];
    public string LineStyle { get; init; } = "solid";
    public double Curvature { get; init; }
    public HighlighterStyle HighlighterStyle { get; init; } = HighlighterStyle.Freehand;
    public double Opacity { get; init; } = DefaultHighlighterOpacity;
    public EraserMode EraserMode { get; init; } = EraserMode.Vector;

    public static double ClampHighlighterOpacity(double value) =>
        double.IsFinite(value) ? Math.Clamp(value, MinHighlighterOpacity, MaxHighlighterOpacity) : DefaultHighlighterOpacity;

    public static bool SupportsSequenceNumber(CaptureTool tool) => tool is
        CaptureTool.Line or CaptureTool.Rectangle or CaptureTool.Ellipse or CaptureTool.Arrow or CaptureTool.Text or CaptureTool.StepStamp;

    public static bool SupportsRecolor(CaptureTool tool) => tool is not (CaptureTool.Mosaic or CaptureTool.Eraser or CaptureTool.Select);

    public double StepStampRadius() => Math.Max(11, Size * 2.5);

    public static void AppendCoalescedPoint(List<CapturePoint> points, CapturePoint next, double width, double height, double minPixelDistance = 2.0)
    {
        if (points.Count == 0)
        {
            points.Add(next);
            return;
        }
        var last = points[^1];
        var dx = (next.X - last.X) * width;
        var dy = (next.Y - last.Y) * height;
        if (dx * dx + dy * dy >= minPixelDistance * minPixelDistance) points.Add(next);
    }

    public static CapturePoint SnapHighlighterLineEnd(CapturePoint start, CapturePoint end, double width, double height)
    {
        var dx = Math.Abs(end.X - start.X) * width;
        var dy = Math.Abs(end.Y - start.Y) * height;
        return dx >= dy ? new CapturePoint(end.X, start.Y) : new CapturePoint(start.X, end.Y);
    }

    public CapturePoint[] CurvePoints(int count = 48) => Enumerable.Range(0, count + 1).Select(index =>
    {
        var position = index / (double)count; var bend = 2 * position * (1 - position) * Curvature;
        return new CapturePoint(Start.X + (End.X - Start.X) * position - (End.Y - Start.Y) * bend, Start.Y + (End.Y - Start.Y) * position + (End.X - Start.X) * bend);
    }).ToArray();
    public Guid Id { get; init; } = Guid.NewGuid();
    public string DisplayText => Tool == CaptureTool.Text && SequenceNumber is { } number ? $"{SequenceLabel(number)} {Text}" : Text;

    public static string SequenceLabel(int number) => number is >= 1 and <= 20 ? char.ConvertFromUtf32(0x245F + number) : $"({number})";

    public double RectangleRadius(double width, double height) => Tool == CaptureTool.Rectangle
        ? Math.Clamp(CornerRadius, 0, Math.Min(Math.Abs(End.X - Start.X) * width, Math.Abs(End.Y - Start.Y) * height) / 2) : 0;

    public bool IsValid => Tool switch
    {
        CaptureTool.Text => !string.IsNullOrWhiteSpace(Text),
        CaptureTool.Select => false,
        CaptureTool.StepStamp => SequenceNumber is >= 1,
        CaptureTool.Rectangle or CaptureTool.Ellipse or CaptureTool.Mosaic => Math.Abs(End.X - Start.X) > 0.002 && Math.Abs(End.Y - Start.Y) > 0.002,
        CaptureTool.Pen => Points.Length > 1,
        CaptureTool.Highlighter => HighlighterStyle == HighlighterStyle.Rectangle
            ? Math.Abs(End.X - Start.X) > 0.002 && Math.Abs(End.Y - Start.Y) > 0.002
            : Points.Length > 1,
        CaptureTool.Eraser => EraserMode == EraserMode.RestoreMask && Points.Length >= 1,
        _ => Math.Abs(End.X - Start.X) > 0.002 || Math.Abs(End.Y - Start.Y) > 0.002,
    };

    /// <summary>箭头头部沿用 mac 的长度规则，短箭头不越过起点。</summary>
    public (CapturePoint Left, CapturePoint Right, CapturePoint Shaft)? ArrowHead(double width, double height)
    {
        var deltaX = (End.X - Start.X) * width;
        var deltaY = (End.Y - Start.Y) * height;
        var length = Math.Sqrt(deltaX * deltaX + deltaY * deltaY);
        if (length < 1) return null;
        var head = Math.Min(length, Math.Max(Size * 3.5, Math.Min(width, height) * 0.03));
        var shaftX = End.X * width - deltaX / length * head;
        var shaftY = End.Y * height - deltaY / length * head;
        return (new(shaftX - deltaY / length * head * 0.45, shaftY + deltaX / length * head * 0.45),
            new(shaftX + deltaY / length * head * 0.45, shaftY - deltaX / length * head * 0.45), new(shaftX, shaftY));
    }

    /// <summary>命中使用像素空间，宽选区不会把斜线的可点击范围拉伸。</summary>
    public bool Hits(CapturePoint point, double width, double height, double tolerance)
    {
        var pointX = point.X * width;
        var pointY = point.Y * height;
        var left = Math.Min(Start.X, End.X) * width;
        var top = Math.Min(Start.Y, End.Y) * height;
        var right = Math.Max(Start.X, End.X) * width;
        var bottom = Math.Max(Start.Y, End.Y) * height;
        if (Tool == CaptureTool.Eraser) return false;
        if (Tool == CaptureTool.StepStamp)
        {
            var radius = StepStampRadius();
            var dx = pointX - Start.X * width;
            var dy = pointY - Start.Y * height;
            return dx * dx + dy * dy <= (radius + tolerance) * (radius + tolerance);
        }
        if (Tool == CaptureTool.Text) return pointX >= left - tolerance && pointX <= right + tolerance && pointY >= top - tolerance && pointY <= bottom + tolerance;
        if (SequenceNumber is not null)
        {
            var badge = CaptureSequenceBadge.For(this, width, height);
            if (Math.Pow(pointX - badge.CenterX, 2) + Math.Pow(pointY - badge.CenterY, 2) <= Math.Pow(badge.Radius + tolerance, 2)) return true;
        }
        var padding = Math.Max(tolerance, Size * 1.5);
        if (Tool == CaptureTool.Mosaic) return pointX >= left && pointX <= right && pointY >= top && pointY <= bottom;
        if (Tool == CaptureTool.Highlighter)
        {
            if (HighlighterStyle == HighlighterStyle.Rectangle)
                return pointX >= left - tolerance && pointX <= right + tolerance && pointY >= top - tolerance && pointY <= bottom + tolerance;
            var strokePadding = Math.Max(tolerance, Size * 0.55 + tolerance);
            return Points.Zip(Points.Skip(1)).Any(pair => Distance(pair.First.X * width, pair.First.Y * height, pair.Second.X * width, pair.Second.Y * height) <= strokePadding);
        }
        if (Tool == CaptureTool.Arrow && Curvature != 0) return CurvePoints().Zip(CurvePoints().Skip(1)).Any(pair => Distance(pair.First.X * width, pair.First.Y * height, pair.Second.X * width, pair.Second.Y * height) <= padding);
        if (Tool == CaptureTool.Pen) return Points.Zip(Points.Skip(1)).Any(pair => Distance(pair.First.X * width, pair.First.Y * height, pair.Second.X * width, pair.Second.Y * height) <= padding);
        if (Tool == CaptureTool.Rectangle)
        {
            var radius = RectangleRadius(width, height);
            var distanceX = Math.Abs(pointX - (left + right) / 2) - (right - left) / 2 + radius;
            var distanceY = Math.Abs(pointY - (top + bottom) / 2) - (bottom - top) / 2 + radius;
            var distance = Math.Sqrt(Math.Pow(Math.Max(distanceX, 0), 2) + Math.Pow(Math.Max(distanceY, 0), 2)) + Math.Min(Math.Max(distanceX, distanceY), 0) - radius;
            return Math.Abs(distance) <= padding;
        }
        if (Tool == CaptureTool.Ellipse)
        {
            var rx = (right - left) / 2;
            var ry = (bottom - top) / 2;
            var cx = (left + right) / 2;
            var cy = (top + bottom) / 2;
            if (rx < 0.5 || ry < 0.5)
                return Distance(cx - rx, cy - ry, cx + rx, cy + ry) <= padding;
            var px = Math.Abs(pointX - cx);
            var py = Math.Abs(pointY - cy);
            if (px == 0 && py == 0) return Math.Min(rx, ry) <= padding;
            // Evolute-based projection converges accurately on any ellipse aspect ratio without getting trapped on axes.
            var angle = Math.Atan2(Math.Max(py, 1e-6) * rx, Math.Max(px, 1e-6) * ry);
            var tx = Math.Cos(angle);
            var ty = Math.Sin(angle);
            for (var iteration = 0; iteration < 6; iteration++)
            {
                var x = rx * tx;
                var y = ry * ty;
                var ex = (rx * rx - ry * ry) * (tx * tx * tx) / rx;
                var ey = (ry * ry - rx * rx) * (ty * ty * ty) / ry;
                var qx = px - ex;
                var qy = py - ey;
                var rx0 = x - ex;
                var ry0 = y - ey;
                var rLength = Math.Sqrt(rx0 * rx0 + ry0 * ry0);
                var qLength = Math.Sqrt(qx * qx + qy * qy);
                if (qLength < 1e-9) break;
                tx = Math.Clamp((qx * rLength / qLength + ex) / rx, 0, 1);
                ty = Math.Clamp((qy * rLength / qLength + ey) / ry, 0, 1);
                var norm = Math.Sqrt(tx * tx + ty * ty);
                if (norm > 1e-9) { tx /= norm; ty /= norm; }
            }
            var dx = px - rx * tx;
            var dy = py - ry * ty;
            return Math.Sqrt(dx * dx + dy * dy) <= padding;
        }
        if (Distance(Start.X * width, Start.Y * height, End.X * width, End.Y * height) <= padding) return true;
        return Tool == CaptureTool.Arrow && ArrowHead(width, height) is { } head &&
            (Distance(head.Left.X, head.Left.Y, End.X * width, End.Y * height) <= padding || Distance(head.Right.X, head.Right.Y, End.X * width, End.Y * height) <= padding);

        double Distance(double startX, double startY, double endX, double endY)
        {
            var deltaX = endX - startX;
            var deltaY = endY - startY;
            var lengthSquared = deltaX * deltaX + deltaY * deltaY;
            var position = lengthSquared == 0 ? 0 : Math.Clamp(((pointX - startX) * deltaX + (pointY - startY) * deltaY) / lengthSquared, 0, 1);
            return Math.Sqrt(Math.Pow(pointX - startX - position * deltaX, 2) + Math.Pow(pointY - startY - position * deltaY, 2));
        }
    }

    /// <summary>拖动整体夹在选区内，保留反向绘制的起点与序号位置。</summary>
    public CaptureAnnotation Moved(double deltaX, double deltaY)
    {
        var minimumX = -Math.Min(Start.X, End.X); var maximumX = 1 - Math.Max(Start.X, End.X);
        var minimumY = -Math.Min(Start.Y, End.Y); var maximumY = 1 - Math.Max(Start.Y, End.Y);
        if (minimumX <= maximumX) deltaX = Math.Clamp(deltaX, minimumX, maximumX);
        if (minimumY <= maximumY) deltaY = Math.Clamp(deltaY, minimumY, maximumY);
        return this with { Start = new(Start.X + deltaX, Start.Y + deltaY), End = new(End.X + deltaX, End.Y + deltaY), Points = Points.Select(point => new CapturePoint(point.X + deltaX, point.Y + deltaY)).ToArray() };
    }
}

/// <summary>编号徽标与 mac 共用起点上方、贴近顶部时改放下方的规则。</summary>
public readonly record struct CaptureSequenceBadge(double CenterX, double CenterY, double Radius, double FontSize)
{
    public static CaptureSequenceBadge For(CaptureAnnotation annotation, double width, double height)
    {
        var font = Math.Max(10, 0.032 * Math.Min(width, height));
        var radius = font * 0.78;
        var offset = annotation.Size / 2 + font * 0.3 + radius;
        var centerY = annotation.Start.Y * height - offset;
        if (centerY - radius < 0) centerY = annotation.Start.Y * height + offset;
        return new(annotation.Start.X * width, centerY, radius, font);
    }
}

/// <summary>落笔、编辑、移动与删除各占一个撤销节点，最多保留最近 50 步。</summary>
public sealed class CaptureDocument
{
    private readonly List<CaptureAnnotation> _annotations = [];
    private readonly List<CaptureAnnotation[]> _undo = [];
    private readonly Stack<CaptureAnnotation[]> _redo = [];
    public IReadOnlyList<CaptureAnnotation> Annotations => _annotations;
    public bool CanUndo => _undo.Count > 0;
    public bool CanRedo => _redo.Count > 0;
    public int NextNumber => _annotations.Max(annotation => annotation.SequenceNumber) is { } number ? number + 1 : 1;

    public void Add(CaptureAnnotation annotation)
    {
        if (!annotation.IsValid) return;
        Checkpoint();
        _annotations.Add(annotation);
    }

    public void Replace(CaptureAnnotation annotation)
    {
        var index = _annotations.FindIndex(existing => existing.Id == annotation.Id);
        if (index < 0 || !annotation.IsValid || _annotations[index] == annotation) return;
        Checkpoint();
        _annotations[index] = annotation;
    }

    /// <summary>
    /// 改颜色：点选过的标注优先（与删除相同），否则改最新添加的那条；作为一个撤销节点。
    /// 马赛克没有颜色、颜色相同或点选的已不存在时不改，返回 false。与 mac ScreenshotAnnotationRecolor 一致。
    /// </summary>
    public bool Recolor(Guid? selected, uint color)
    {
        var target = selected is { } id ? _annotations.FirstOrDefault(annotation => annotation.Id == id) : _annotations.LastOrDefault();
        if (target is null || !CaptureAnnotation.SupportsRecolor(target.Tool) || target.Color == color) return false;
        Replace(target with { Color = color });
        return true;
    }

    public void Delete(Guid id, bool renumber = true) => DeleteBatch([id], renumber);

    public int DeleteBatch(IEnumerable<Guid> ids, bool renumber = true)
    {
        ArgumentNullException.ThrowIfNull(ids);
        var targets = ids as IReadOnlySet<Guid> ?? new HashSet<Guid>(ids);
        if (targets.Count == 0) return 0;
        var anyMatch = false;
        var anyNumbered = false;
        foreach (var annotation in _annotations)
        {
            if (!targets.Contains(annotation.Id)) continue;
            anyMatch = true;
            if (annotation.SequenceNumber is not null) anyNumbered = true;
        }
        if (!anyMatch) return 0;
        Checkpoint();
        var removed = _annotations.RemoveAll(annotation => targets.Contains(annotation.Id));
        if (anyNumbered && renumber) RenumberSequences();
        return removed;
    }

    /// <summary>
    /// 一次替换一批标注（AI 助手的一轮结果），只占一个撤销节点；没有实际变化时不产生节点。返回新增与删除的总数。
    /// </summary>
    public int ApplyBatch(IEnumerable<Guid> remove, IEnumerable<CaptureAnnotation> add)
    {
        ArgumentNullException.ThrowIfNull(remove);
        ArgumentNullException.ThrowIfNull(add);
        var targets = new HashSet<Guid>(remove);
        var added = add.Where(annotation => annotation.IsValid).ToArray();
        var removing = _annotations.Count(annotation => targets.Contains(annotation.Id));
        if (added.Length + removing == 0) return 0;
        Checkpoint();
        _annotations.RemoveAll(annotation => targets.Contains(annotation.Id));
        _annotations.AddRange(added);
        return added.Length + removing;
    }

    private void RenumberSequences()
    {
        var next = 1;
        for (var current = 0; current < _annotations.Count; current++)
            if (_annotations[current].SequenceNumber is not null) _annotations[current] = _annotations[current] with { SequenceNumber = next++ };
    }

    private void Checkpoint()
    {
        _undo.Add(_annotations.ToArray());
        if (_undo.Count > 50) _undo.RemoveAt(0);
        _redo.Clear();
    }

    public void Undo()
    {
        if (!CanUndo) return;
        _redo.Push(_annotations.ToArray());
        _annotations.Clear();
        _annotations.AddRange(_undo[^1]);
        _undo.RemoveAt(_undo.Count - 1);
    }

    public void Redo()
    {
        if (!CanRedo) return;
        _undo.Add(_annotations.ToArray());
        _annotations.Clear();
        _annotations.AddRange(_redo.Pop());
    }

    public void Clear() { _annotations.Clear(); _undo.Clear(); _redo.Clear(); }

    /// <summary>加载已有标注（如从钉图恢复再编辑），不产生撤销节点。</summary>
    public void Load(IEnumerable<CaptureAnnotation> annotations)
    {
        ArgumentNullException.ThrowIfNull(annotations);
        Clear();
        foreach (var annotation in annotations)
        {
            if (annotation.IsValid) _annotations.Add(annotation);
        }
    }

    /// <summary>选区变化后让标注留在原来的画面位置。</summary>
    public static CaptureAnnotation Rebased(CaptureAnnotation annotation, CaptureRegion oldRegion, CaptureRegion newRegion)
    {
        CapturePoint Point(CapturePoint point) => new((oldRegion.X + point.X * oldRegion.Width - newRegion.X) / newRegion.Width, (oldRegion.Y + point.Y * oldRegion.Height - newRegion.Y) / newRegion.Height);
        return annotation with { Start = Point(annotation.Start), End = Point(annotation.End), Points = annotation.Points.Select(Point).ToArray() };
    }

    public void Rebase(CaptureRegion oldRegion, CaptureRegion newRegion)
    {
        if (!oldRegion.IsValid || !newRegion.IsValid) throw new ArgumentException("截图选区无效");
        if (oldRegion == newRegion) return;
        CaptureAnnotation Transform(CaptureAnnotation annotation) => Rebased(annotation, oldRegion, newRegion);
        for (var index = 0; index < _annotations.Count; index++) _annotations[index] = Transform(_annotations[index]);
        for (var index = 0; index < _undo.Count; index++) _undo[index] = _undo[index].Select(Transform).ToArray();
        var redo = _redo.Select(checkpoint => checkpoint.Select(Transform).ToArray()).ToArray();
        _redo.Clear();
        foreach (var checkpoint in redo.Reverse()) _redo.Push(checkpoint);
    }
}
