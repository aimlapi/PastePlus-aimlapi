using PastePlus.Core.Presentation;

namespace PastePlus.Tests;

public class LiftedCardTests
{
    private static CardPicture Solid(int width, int height, uint argb) => new CardPicture([.. Enumerable.Repeat((byte)255, width * height * 4)], width, height).Silhouette(argb);

    private static uint At(CardPicture picture, double x, double y)
    {
        var index = ((int)y * picture.Width + (int)x) * 4;
        return (uint)(picture.Pixels[index + 3] << 24 | picture.Pixels[index + 2] << 16 | picture.Pixels[index + 1] << 8 | picture.Pixels[index]);
    }

    [Fact]
    public void DrawingKeepsColorsAndLeavesTheRestTransparent()
    {
        var picture = new CardPicture(40, 40);
        picture.Draw(Solid(20, 20, 0xFF3366CC), 20, 20);
        Assert.Equal(0xFF3366CCu, At(picture, 20, 20));
        Assert.Equal(0xFF3366CCu, At(picture, 10, 10));
        Assert.Equal(0u, At(picture, 8, 20));
        Assert.Equal(0u, At(picture, 31, 20));
    }

    [Fact]
    public void TurningClockwiseMovesTheTopToTheRight()
    {
        var picture = new CardPicture(60, 60);
        picture.Draw(Solid(4, 40, 0xFFFFFFFF), 30, 30, 20);
        Assert.Equal(0xFFFFFFFFu, At(picture, 35, 15));
        Assert.Equal(0u, At(picture, 25, 15));
        Assert.Equal(0xFFFFFFFFu, At(picture, 24, 45));
    }

    [Fact]
    public void ShrinkingAveragesNeighbours()
    {
        var stripes = new CardPicture(4, 2);
        for (var index = 0; index < 8; index++)
        {
            for (var channel = 0; channel < 4; channel++) stripes.Pixels[index * 4 + channel] = index % 2 == 0 ? (byte)200 : (byte)100;
        }
        Assert.All(stripes.Resized(2, 1).Pixels, value => Assert.Equal(150, value));
    }

    [Fact]
    public void TranslucentCardsHideWhatIsBehind()
    {
        // 四分之一不透明的蓝色卡片，左上角是空的圆角，旁边一点是抗锯齿。
        var card = Solid(40, 40, 0x400000FF);
        for (var channel = 0; channel < 4; channel++)
        {
            card.Pixels[channel] = 0;
            card.Pixels[4 + channel] /= 2;
        }
        var backed = card.Backed(0xFFFFFFFF);
        Assert.Equal(0xFFBFBFFFu, At(backed, 20, 20));
        Assert.Equal(0u, At(backed, 0, 0));
        Assert.InRange(At(backed, 1, 0) >> 24, 120u, 160u);
        var solid = Solid(40, 40, 0xFF204060);
        Assert.Same(solid, solid.Backed(0xFFFFFFFF));
        Assert.Equal(0xFFu, At(LiftedCard.Compose(card, 1, null, 1, isStill: true, 0xFFFFFFFF, 0).Picture, 40, 40) >> 24);
    }

    [Fact]
    public void SeveralCardsShowMoreThanOne()
    {
        var card = Solid(176, 176, 0xFF204060);
        var one = LiftedCard.Compose(card, 1, null, 1, isStill: false, 0xFFFFFFFF, 0xFF808080);
        var three = LiftedCard.Compose(card, 3, Solid(24, 24, 0xFFFF0000), 1, isStill: false, 0xFFFFFFFF, 0xFF808080);
        Assert.Equal((216, 216), (one.Picture.Width, one.Picture.Height));
        Assert.Equal(0xFF204060u, At(one.Picture, 108, 108));
        // 条数写在右上角，跟着卡片一起倾斜，但字是正的。
        Assert.Equal(0xFFFF0000u, At(three.Picture, 108 + 82 - 4, 108 - 82 - 4));
        Assert.NotEqual(0xFFFF0000u, At(one.Picture, 108 + 82 - 4, 108 - 82 - 4));
        Assert.Contains(Enumerable.Range(0, three.Picture.Width), x => At(three.Picture, x, 200) >> 24 > At(one.Picture, x, 200) >> 24);
    }

    [Theory]
    [InlineData(1.0)]
    [InlineData(1.5)]
    public void CursorStaysOnTheSamePartOfTheCard(double scale)
    {
        var side = (int)(300 * scale);
        var card = Solid(side, side, 0xFF204060);
        var lifted = LiftedCard.Compose(card, 1, null, scale, isStill: false, 0, 0);
        Assert.Equal(260 * scale, lifted.Picture.Width, 1);
        var (x, y) = lifted.Anchor(side / 2.0, side / 2.0, side, side);
        Assert.Equal((lifted.Picture.Width / 2.0, lifted.Picture.Height / 2.0), (x, y));
        // 按在左上角：图上也在左上角，向左倾斜时比原来低一点。
        (x, y) = lifted.Anchor(0, 0, side, side);
        Assert.InRange(x, 10 * scale, 20 * scale);
        Assert.InRange(y, 20 * scale, 30 * scale);
        // 横向的一行有一部分画在外面时，锚点也不能跑出图片。
        (x, y) = lifted.Anchor(-5000, 9000, side, side);
        Assert.Equal((0, lifted.Picture.Height), (x, y));
    }

    [Fact]
    public void HeldCardLeavesRoomForTheCursor()
    {
        var lifted = LiftedCard.Compose(Solid(340, 60, 0xFF204060), 1, null, 2, isStill: true, 0, 0);
        Assert.Equal(92 * 2 + 12, lifted.Held.Width);
        for (var x = 0; x < lifted.Held.Width; x++) Assert.Equal(0u, At(lifted.Held, x, 20) >> 24);
        Assert.Contains(Enumerable.Range(28, lifted.Held.Height - 28), y => At(lifted.Held, lifted.Held.Width / 2, y) >> 24 > 200);
    }

    [Fact]
    public void RingStartsAtTheTopAndRunsClockwise()
    {
        Assert.Equal((16, 0), DeviceBarRing.Points(32, 9, 0)[0]);
        Same((32, 16), DeviceBarRing.Points(32, 9, 0.25)[^1]);
        Same((16, 32), DeviceBarRing.Points(32, 9, 0.5)[^1]);
        Same((0, 16), DeviceBarRing.Points(32, 9, 0.75)[^1]);
        Same((16, 0), DeviceBarRing.Points(32, 9, 1)[^1]);
        Same((32, 0), DeviceBarRing.Points(32, 0, 0.125)[^1]);
        foreach (var (x, y) in DeviceBarRing.Points(32, 9, 1))
        {
            Assert.InRange(x, -0.001, 32.001);
            Assert.InRange(y, -0.001, 32.001);
        }

        static void Same((double X, double Y) expected, (double X, double Y) actual)
        {
            Assert.Equal(expected.X, actual.X, 6);
            Assert.Equal(expected.Y, actual.Y, 6);
        }
    }

    [Theory]
    [InlineData(2, DeviceBarStyle.Shared)]
    [InlineData(4, DeviceBarStyle.Tiles)]
    public void CardsFlyIntoTheIconInsideTheDevice(int count, DeviceBarStyle style)
    {
        var layout = DeviceBarLayout.Shared(count, 360, 92);
        Assert.Equal(style, layout.Style);
        Assert.All(layout.Chips, chip =>
        {
            var icon = layout.Icon(chip);
            Assert.True(icon.X >= chip.X && icon.Right <= chip.Right && icon.Y >= chip.Y && icon.Bottom <= chip.Bottom);
        });
    }
}
