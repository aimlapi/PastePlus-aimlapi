namespace PastePlus.Core.Presentation;

public enum DeviceBarStyle
{
    /// <summary>宽面板：一行，宽度跟着名字走。</summary>
    Strip,
    /// <summary>托盘的小面板：一行平分，图标在左、文字在右。</summary>
    Shared,
    /// <summary>小面板里有三四台设备：图标在上、文字在下。</summary>
    Tiles,
}

public readonly record struct DeviceChipFrame(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
}

/// <summary>
/// 「设备栏」的排布，与 mac 的 DeviceBarLayout 相同：拖起卡片时，面板的工具栏让出位置，显示可以发送到的设备。
/// 坐标原点在设备栏窗口的左上角。窗口比设备大一圈，靠近时的放大不会被裁掉。
/// </summary>
public sealed record DeviceBarLayout(DeviceBarStyle Style, double Width, double Height, IReadOnlyList<DeviceChipFrame> Chips)
{
    public const double Bleed = 14;
    public const double Spacing = 8;
    public const double MinimumChipWidth = 112;
    public const double MaximumChipWidth = 216;
    public const int MaximumSharedChips = 4;
    /// <summary>光标离设备这么近就算停在它上面，两台设备之间没有够不着的缝。</summary>
    public const double Reach = 8;

    /// <summary>宽面板的一行。放不下时先变窄，再放不下就省去排在后面的。</summary>
    /// <param name="ideals">每台设备完整写出名字需要的宽度。</param>
    /// <param name="available">工具栏的宽度。</param>
    public static DeviceBarLayout Strip(IReadOnlyList<double> ideals, double available, double chipHeight)
    {
        var room = Math.Max(MinimumChipWidth, available - 2 * Spacing);
        var fitting = Math.Max(1, (int)((room + Spacing) / (MinimumChipWidth + Spacing)));
        var widths = ideals.Take(fitting).Select(ideal => Math.Clamp(ideal, MinimumChipWidth, MaximumChipWidth)).ToArray();
        var gaps = Math.Max(0, widths.Length - 1) * Spacing;
        // 从最宽的开始收窄，短名字不受影响。
        var limit = MaximumChipWidth;
        while (widths.Sum(width => Math.Min(width, limit)) + gaps > room && limit > MinimumChipWidth) limit--;
        var chips = new List<DeviceChipFrame>();
        var x = Bleed;
        foreach (var width in widths.Select(width => Math.Min(width, limit)))
        {
            chips.Add(new DeviceChipFrame(x, Bleed, width, chipHeight));
            x += width + Spacing;
        }
        return new DeviceBarLayout(DeviceBarStyle.Strip, chips.Sum(chip => chip.Width) + gaps + 2 * Bleed, chipHeight + 2 * Bleed, chips);
    }

    /// <summary>小面板的一行，平分整个宽度。</summary>
    public static DeviceBarLayout Shared(int count, double width, double height)
    {
        const double gap = 6;
        count = Math.Clamp(count, 0, MaximumSharedChips);
        var style = count > 2 ? DeviceBarStyle.Tiles : DeviceBarStyle.Shared;
        var chipHeight = Math.Min(height - 2 * gap, style == DeviceBarStyle.Tiles ? 62 : 46);
        var chipWidth = (width - 2 * Spacing - gap * Math.Max(0, count - 1)) / Math.Max(count, 1);
        return new DeviceBarLayout(style, width + 2 * Bleed, height + 2 * Bleed, [.. Enumerable.Range(0, count).Select(index =>
            new DeviceChipFrame(Bleed + Spacing + index * (chipWidth + gap), Bleed + (height - chipHeight) / 2, chipWidth, chipHeight))]);
    }

    public double IconSize => Style == DeviceBarStyle.Shared ? 28 : 26;

    /// <summary>设备图标的位置，卡片飞到这里。</summary>
    public DeviceChipFrame Icon(DeviceChipFrame chip) => Style switch
    {
        DeviceBarStyle.Strip => new(chip.X + 7, chip.Y + (chip.Height - IconSize) / 2, IconSize, IconSize),
        DeviceBarStyle.Shared => new(chip.X + 9, chip.Y + (chip.Height - IconSize) / 2, IconSize, IconSize),
        _ => new(chip.X + (chip.Width - IconSize) / 2, chip.Y + 6, IconSize, IconSize),
    };

    /// <summary>光标停在第几台设备上，不在任何一台上时返回 -1。</summary>
    public int ChipAt(double x, double y)
    {
        var (nearest, best) = (-1, Reach);
        for (var index = 0; index < Chips.Count; index++)
        {
            var chip = Chips[index];
            var dx = Math.Max(Math.Max(chip.X - x, 0), x - chip.Right);
            var dy = Math.Max(Math.Max(chip.Y - y, 0), y - chip.Bottom);
            var distance = Math.Sqrt(dx * dx + dy * dy);
            if (distance < best || (nearest < 0 && distance <= best)) (nearest, best) = (index, distance);
        }
        return nearest;
    }
}

/// <summary>图标外面的一圈进度：从正上方开始，顺时针走一圈的圆角方框。</summary>
public static class DeviceBarRing
{
    private const double Step = 1.5;

    /// <param name="side">方框的边长。</param>
    /// <param name="fraction">走了几分之几，0 到 1。</param>
    public static IReadOnlyList<(double X, double Y)> Points(double side, double corner, double fraction)
    {
        corner = Math.Clamp(corner, 0, side / 2);
        var straight = side - 2 * corner;
        var quarter = straight + corner * Math.PI / 2;
        var length = quarter * 4 * Math.Clamp(fraction, 0, 1);
        var count = Math.Max(1, (int)Math.Ceiling(length / Step));
        return [.. Enumerable.Range(0, count + 1).Select(index => At(length * index / count))];

        (double X, double Y) At(double distance)
        {
            // 每条边连同它后面的圆角算一段，四段只差转 90 度。
            var position = distance + straight / 2;
            var turns = (int)(position / quarter);
            var rest = position - turns * quarter;
            var angle = corner > 0 ? Math.Max(0, rest - straight) / corner : 0;
            var (x, y) = (corner + Math.Min(rest, straight) + corner * Math.Sin(angle), corner - corner * Math.Cos(angle));
            for (; turns > 0; turns--) (x, y) = (side - y, x);
            return (x, y);
        }
    }
}

/// <summary>发送以后，设备栏还要停留多久。</summary>
public static class DeviceBarTiming
{
    /// <summary>这么久还没送到，就先把工具栏还给用户，进度转到原来的卡片上。</summary>
    public static readonly TimeSpan Patience = TimeSpan.FromSeconds(1.6);
    /// <summary>送到以后打勾停一下。</summary>
    public static readonly TimeSpan Success = TimeSpan.FromSeconds(1);
    /// <summary>没送到时要留够时间看清原因。</summary>
    public static readonly TimeSpan Failure = TimeSpan.FromSeconds(3);
    /// <summary>停在不能发送的设备上松手，说明原因。</summary>
    public static readonly TimeSpan Refusal = TimeSpan.FromSeconds(1.4);
    /// <summary>卡片飞进图标要的时间。</summary>
    public static readonly TimeSpan Flight = TimeSpan.FromSeconds(0.34);
}
