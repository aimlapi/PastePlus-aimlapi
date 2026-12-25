namespace PastePlus.Core.Presentation;

/// <summary>一张 BGRA 预乘透明度的图，用来合成拎起来的卡片。</summary>
public sealed class CardPicture
{
    public CardPicture(byte[] pixels, int width, int height)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(width);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(height);
        if (pixels.Length < width * height * 4) throw new ArgumentException("像素数据不够", nameof(pixels));
        (Pixels, Width, Height) = (pixels, width, height);
    }

    public CardPicture(int width, int height) : this(new byte[Math.Max(1, width) * Math.Max(1, height) * 4], Math.Max(1, width), Math.Max(1, height)) { }

    public byte[] Pixels { get; }
    public int Width { get; }
    public int Height { get; }

    /// <summary>按面积平均缩放，缩小以后文字的边缘不会断。</summary>
    public CardPicture Resized(int width, int height)
    {
        if (width == Width && height == Height) return this;
        var result = new CardPicture(width, height);
        var (stepX, stepY) = ((double)Width / result.Width, (double)Height / result.Height);
        for (var y = 0; y < result.Height; y++)
        {
            var (top, bottom) = Span(y, stepY, Height);
            for (var x = 0; x < result.Width; x++)
            {
                var (left, right) = Span(x, stepX, Width);
                var count = (right - left) * (bottom - top);
                for (var channel = 0; channel < 4; channel++)
                {
                    var sum = 0;
                    for (var row = top; row < bottom; row++)
                    {
                        for (var column = left; column < right; column++) sum += Pixels[(row * Width + column) * 4 + channel];
                    }
                    result.Pixels[(y * result.Width + x) * 4 + channel] = (byte)(sum / count);
                }
            }
        }
        return result;

        static (int From, int To) Span(int index, double step, int limit)
        {
            var from = Math.Min((int)(index * step), limit - 1);
            return (from, Math.Clamp((int)Math.Ceiling((index + 1) * step), from + 1, limit));
        }
    }

    /// <summary>缩到最长边不超过 <paramref name="edge"/>，本来就小的不放大。</summary>
    public CardPicture Fitted(double edge)
    {
        var fit = Math.Min(1, edge / Math.Max(Width, Height));
        return fit >= 1 ? this : Resized(Math.Max(1, (int)Math.Round(Width * fit)), Math.Max(1, (int)Math.Round(Height * fit)));
    }

    /// <summary>只留下形状，涂成一个颜色。</summary>
    /// <param name="argb">0xAARRGGBB，没有预乘。</param>
    public CardPicture Silhouette(uint argb)
    {
        var result = new CardPicture(Width, Height);
        var opacity = (argb >> 24) / 255.0;
        for (var index = 0; index < Width * Height * 4; index += 4)
        {
            var alpha = Pixels[index + 3] * opacity;
            result.Pixels[index] = (byte)((argb & 0xFF) * alpha / 255);
            result.Pixels[index + 1] = (byte)(((argb >> 8) & 0xFF) * alpha / 255);
            result.Pixels[index + 2] = (byte)(((argb >> 16) & 0xFF) * alpha / 255);
            result.Pixels[index + 3] = (byte)alpha;
        }
        return result;
    }

    /// <summary>
    /// 垫上一层不透明的底色，圆角外面仍然是空的。选中的卡片和流光玻璃主题的卡片是半透明的，
    /// 拎起来以后不垫的话，下面卡片的文字会透上来，混在一起。
    /// </summary>
    /// <param name="argb">0xAARRGGBB，不透明的颜色。</param>
    public CardPicture Backed(uint argb)
    {
        // 卡片中间最透明的地方，就是它的底色有多透明。边缘比它还淡的是抗锯齿，按比例垫。
        var fill = 255;
        for (var y = Height / 5; y < Height - Height / 5; y++)
        {
            for (var x = Width / 5; x < Width - Width / 5; x++) fill = Math.Min(fill, Pixels[(y * Width + x) * 4 + 3]);
        }
        if (fill is 255 or < 8) return this;
        var result = new CardPicture(Width, Height);
        for (var index = 0; index < Width * Height * 4; index += 4)
        {
            var alpha = Pixels[index + 3];
            var rest = Math.Min(1.0, (double)alpha / fill) * (255 - alpha) / 255;
            result.Pixels[index] = (byte)Math.Round(Pixels[index] + (argb & 0xFF) * rest);
            result.Pixels[index + 1] = (byte)Math.Round(Pixels[index + 1] + ((argb >> 8) & 0xFF) * rest);
            result.Pixels[index + 2] = (byte)Math.Round(Pixels[index + 2] + ((argb >> 16) & 0xFF) * rest);
            result.Pixels[index + 3] = (byte)Math.Round(alpha + 255 * rest);
        }
        return result;
    }

    /// <summary>把另一张图按中心点画上来，顺时针转 <paramref name="degrees"/> 度。</summary>
    public void Draw(CardPicture source, double centerX, double centerY, double degrees = 0)
    {
        var (sin, cos) = Math.SinCos(degrees * Math.PI / 180);
        var (halfWidth, halfHeight) = (source.Width / 2.0, source.Height / 2.0);
        var reachX = Math.Abs(halfWidth * cos) + Math.Abs(halfHeight * sin) + 1;
        var reachY = Math.Abs(halfWidth * sin) + Math.Abs(halfHeight * cos) + 1;
        var (left, right) = (Math.Max(0, (int)(centerX - reachX)), Math.Min(Width - 1, (int)Math.Ceiling(centerX + reachX)));
        var (top, bottom) = (Math.Max(0, (int)(centerY - reachY)), Math.Min(Height - 1, (int)Math.Ceiling(centerY + reachY)));
        for (var y = top; y <= bottom; y++)
        {
            for (var x = left; x <= right; x++)
            {
                var (dx, dy) = (x + 0.5 - centerX, y + 0.5 - centerY);
                Blend((y * Width + x) * 4, source, dx * cos + dy * sin + halfWidth - 0.5, dy * cos - dx * sin + halfHeight - 0.5);
            }
        }
    }

    /// <summary>取相邻四个点的平均，盖在这一点上。</summary>
    private void Blend(int target, CardPicture source, double x, double y)
    {
        var (left, top) = ((int)Math.Floor(x), (int)Math.Floor(y));
        if (left < -1 || top < -1 || left >= source.Width || top >= source.Height) return;
        var (right, bottom) = (x - left, y - top);
        Span<double> color = stackalloc double[4];
        Add(color, left, top, (1 - right) * (1 - bottom));
        Add(color, left + 1, top, right * (1 - bottom));
        Add(color, left, top + 1, (1 - right) * bottom);
        Add(color, left + 1, top + 1, right * bottom);
        var rest = 1 - color[3] / 255;
        for (var channel = 0; channel < 4; channel++)
        {
            Pixels[target + channel] = (byte)Math.Min(255, Math.Round(color[channel] + Pixels[target + channel] * rest));
        }

        void Add(Span<double> sum, int column, int row, double weight)
        {
            if (column < 0 || row < 0 || column >= source.Width || row >= source.Height) return;
            var index = (row * source.Width + column) * 4;
            for (var channel = 0; channel < 4; channel++) sum[channel] += source.Pixels[index + channel] * weight;
        }
    }

    /// <summary>模糊，连续三遍接近高斯。用来画阴影。</summary>
    public void Blur(int radius)
    {
        if (radius < 1) return;
        var line = new int[Math.Max(Width, Height)];
        for (var pass = 0; pass < 3; pass++)
        {
            for (var channel = 0; channel < 4; channel++)
            {
                for (var y = 0; y < Height; y++) Smooth(y * Width * 4 + channel, 4, Width);
                for (var x = 0; x < Width; x++) Smooth(x * 4 + channel, Width * 4, Height);
            }
        }

        void Smooth(int start, int step, int length)
        {
            for (var index = 0; index < length; index++) line[index] = Pixels[start + index * step];
            var sum = 0;
            for (var index = 0; index <= Math.Min(radius, length - 1); index++) sum += line[index];
            for (var index = 0; index < length; index++)
            {
                Pixels[start + index * step] = (byte)(sum / (2 * radius + 1));
                if (index + radius + 1 < length) sum += line[index + radius + 1];
                if (index - radius >= 0) sum -= line[index - radius];
            }
        }
    }
}

/// <summary>拎起来的卡片跟着光标走时的样子，对应 mac 的 RecordDragImage。尺寸都是物理像素。</summary>
/// <param name="Picture">刚拎起来时。</param>
/// <param name="Held">停在设备上时：缩小，让到光标右下方，设备的名字始终看得见。左上角就是光标的位置。</param>
public sealed record LiftedCard(CardPicture Picture, CardPicture Held)
{
    private const double Margin = 20;
    private const double MaximumEdge = 220;
    private const double HeldEdge = 92;
    /// <summary>缩小的卡片离光标多远（逻辑像素）。</summary>
    public const double HeldOffsetX = 6;
    public const double HeldOffsetY = 14;

    private double Fit { get; init; }
    private double Tilt { get; init; }

    /// <param name="card">卡片原来的样子。</param>
    /// <param name="count">一起拎起来的条数。</param>
    /// <param name="badge">写着条数的小圆牌。</param>
    /// <param name="scale">屏幕缩放。</param>
    /// <param name="isStill">减弱动态效果时不倾斜。</param>
    /// <param name="surface">不透明的底色，垫在卡片下面，也是叠在后面的卡片的颜色，0xAARRGGBB。</param>
    /// <param name="line">叠在后面的卡片的描边。</param>
    public static LiftedCard Compose(CardPicture card, int count, CardPicture? badge, double scale, bool isStill, uint surface, uint line)
    {
        var isRow = card.Width > card.Height * 3;
        var front = card.Backed(surface).Fitted((isRow ? 300 : MaximumEdge) * scale);
        // 矮长的一行转太多会显得很斜。
        var tilt = isStill ? 0 : isRow ? -1.2 : -3;
        var margin = Margin * scale;
        var picture = new CardPicture((int)Math.Ceiling(front.Width + margin * 2), (int)Math.Ceiling(front.Height + margin * 2));
        var (centerX, centerY) = (picture.Width / 2.0, picture.Height / 2.0);

        var shadow = new CardPicture(picture.Width, picture.Height);
        shadow.Draw(front.Silhouette(0x50000000), centerX, centerY + 6 * scale, tilt);
        shadow.Blur((int)Math.Round(4 * scale));
        picture.Draw(shadow, centerX, centerY);
        if (count > 1)
        {
            var (edge, fill) = (front.Silhouette(line), front.Resized(Math.Max(1, front.Width - (int)Math.Ceiling(2 * scale)), Math.Max(1, front.Height - (int)Math.Ceiling(2 * scale))).Silhouette(surface));
            for (var step = Math.Min(count - 1, 2); step > 0; step--)
            {
                var (x, y, angle) = (centerX + step * 3 * scale, centerY + step * 3 * scale, tilt * (1 - step * 1.4));
                picture.Draw(edge, x, y, angle);
                picture.Draw(fill, x, y, angle);
            }
        }
        picture.Draw(front, centerX, centerY, tilt);
        if (count > 1 && badge is not null)
        {
            var (x, y) = Turn(front.Width / 2.0 - 6 * scale, 6 * scale - front.Height / 2.0, tilt);
            picture.Draw(badge, centerX + x, centerY + y);
        }

        var small = picture.Fitted(HeldEdge * scale);
        var held = new CardPicture(small.Width + (int)(HeldOffsetX * scale), small.Height + (int)(HeldOffsetY * scale));
        held.Draw(small, held.Width - small.Width / 2.0, held.Height - small.Height / 2.0);
        return new LiftedCard(picture, held) { Fit = (double)front.Width / card.Width, Tilt = tilt };
    }

    /// <summary>光标按在卡片的哪里，拎起来以后就还在哪里。</summary>
    /// <param name="x">离卡片左边多远。</param>
    /// <param name="y">离卡片上边多远。</param>
    /// <param name="width">卡片原来的宽度。</param>
    /// <param name="height">卡片原来的高度。</param>
    public (double X, double Y) Anchor(double x, double y, double width, double height)
    {
        var (dx, dy) = Turn((x - width / 2) * Fit, (y - height / 2) * Fit, Tilt);
        return (Math.Clamp(Picture.Width / 2.0 + dx, 0, Picture.Width), Math.Clamp(Picture.Height / 2.0 + dy, 0, Picture.Height));
    }

    private static (double X, double Y) Turn(double x, double y, double degrees)
    {
        var (sin, cos) = Math.SinCos(degrees * Math.PI / 180);
        return (x * cos - y * sin, x * sin + y * cos);
    }
}
