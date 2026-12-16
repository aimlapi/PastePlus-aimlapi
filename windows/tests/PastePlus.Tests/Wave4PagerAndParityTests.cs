using PastePlus.Core.Services;

namespace PastePlus.Tests;

public sealed class Wave4PagerAndParityTests
{
    [Fact]
    public void LongImagePagePlannerKeepsShortImagesAsSinglePage()
    {
        var energies = new double[1300];
        Array.Fill(energies, 0.5);

        var slices = LongImagePagePlanner.PlanPages(
            imageWidth: 900,
            imageHeight: 1300,
            rowEnergies: energies,
            aspect: LongImagePageAspectRatio.ThreeByFour);

        var single = Assert.Single(slices);
        Assert.Equal(0, single.Index);
        Assert.Equal(0, single.StartY);
        Assert.Equal(1300, single.Height);
    }

    [Fact]
    public void LongImagePagePlannerSnapsCutsIntoWhitespaceValleysAndCoversFullHeight()
    {
        const int width = 600;
        const int height = 2400;
        Assert.Equal(800, LongImagePageAspectRatio.ThreeByFour.HeightForWidth(width));

        var energies = new double[height];
        Array.Fill(energies, 0.85);
        for (int y = 760; y <= 790; y++) energies[y] = 0.0;
        for (int y = 1510; y <= 1545; y++) energies[y] = 0.0;

        var slices = LongImagePagePlanner.PlanPages(width, height, energies, LongImagePageAspectRatio.ThreeByFour);

        Assert.True(slices.Count >= 3);
        Assert.Equal(0, slices[0].StartY);
        Assert.Equal(height, slices[^1].EndY);
        for (int i = 1; i < slices.Count; i++)
        {
            Assert.Equal(slices[i - 1].EndY, slices[i].StartY);
        }

        Assert.InRange(slices[0].EndY, 760, 790);
        Assert.InRange(slices[1].EndY, 1510, 1545);
    }

    [Fact]
    public void ComputeRowEnergyProfileIdentifiesTextBandsVsWhitespace()
    {
        const int width = 32;
        const int height = 120;
        const int stride = width * 4;
        var bgra = new byte[height * stride];
        Array.Fill(bgra, (byte)255);

        for (int y = 20; y < 40; y++)
        {
            for (int x = 0; x < width; x++)
            {
                if ((x + y) % 2 == 0)
                {
                    int idx = y * stride + x * 4;
                    bgra[idx] = 20;
                    bgra[idx + 1] = 20;
                    bgra[idx + 2] = 20;
                }
            }
        }

        var energies = LongImagePagePlanner.ComputeRowEnergyProfile(bgra, width, height, stride);
        Assert.Equal(height, energies.Length);
        Assert.True(energies[30] > 0.5);
        Assert.Equal(0.0, energies[5]);
        Assert.Equal(0.0, energies[80]);
    }

    [Fact]
    public void ChatPrivacyRedactionPolicyMatchesSwiftHeuristics()
    {
        var avatar = new ScreenshotNormalizedBox(0.03, 0.16, 0.08, 0.08);
        var textBoxes = new List<ChatOcrTextBox>
        {
            new("Alice Chen", new ScreenshotNormalizedBox(0.36, 0.03, 0.28, 0.04)),
            new("14:35", new ScreenshotNormalizedBox(0.44, 0.11, 0.12, 0.03)),
            new("Alice Chen", new ScreenshotNormalizedBox(0.13, 0.165, 0.18, 0.035)),
            new("Here is the rollout plan for next Monday morning across all environments.",
                new ScreenshotNormalizedBox(0.13, 0.21, 0.62, 0.08)),
        };

        var redactions = ChatPrivacyRedactionPolicy.PlanRedactions([avatar], [], textBoxes);

        Assert.Contains(redactions, r => r.MinX < 0.05 && r.MinY < 0.20);
        Assert.Contains(redactions, r => r.MinY < 0.05 && r.MinX > 0.30);
        Assert.Contains(redactions, r => r.MinX is > 0.10 and < 0.20 && r.MinY is > 0.14 and < 0.19);
        Assert.DoesNotContain(redactions, r => r.MinY <= 0.11 && r.MaxY >= 0.14 && r.MinX > 0.35);
        Assert.DoesNotContain(redactions, r => r.MaxX > 0.55 && r.MinY >= 0.20);
    }

    [Fact]
    public void LongImagePagePlannerGuardsStrideOverflowAndNonFiniteParameters()
    {
        var smallBuffer = new byte[64];
        Assert.Empty(LongImagePagePlanner.ComputeRowEnergyProfile(smallBuffer, width: 0x2000_0000, height: 2, bytesPerRow: 16));
        Assert.Empty(LongImagePagePlanner.ComputeRowEnergyProfile(smallBuffer, width: 0x2000_0000, height: 2, bytesPerRow: -16));

        var energies = new double[2400];
        Array.Fill(energies, 0.5);
        energies[790] = double.NaN;
        energies[805] = double.PositiveInfinity;

        var slices = LongImagePagePlanner.PlanPages(
            imageWidth: 600,
            imageHeight: 2400,
            rowEnergies: energies,
            aspect: LongImagePageAspectRatio.ThreeByFour,
            searchWindowFraction: double.NaN,
            minimumSliceHeightFraction: double.PositiveInfinity);

        Assert.True(slices.Count >= 3);
        Assert.Equal(0, slices[0].StartY);
        Assert.Equal(2400, slices[^1].EndY);
        for (int i = 1; i < slices.Count; i++)
        {
            Assert.True(slices[i - 1].Height > 0);
            Assert.Equal(slices[i - 1].EndY, slices[i].StartY);
        }
    }

    [Fact]
    public void ChatPrivacyRedactionPolicyHandlesSignedPercentTabsAndNonFiniteBoxes()
    {
        var clamped = new ScreenshotNormalizedBox(double.NaN, double.NegativeInfinity, double.PositiveInfinity, double.NaN).Clamped();
        Assert.Equal(new ScreenshotNormalizedBox(0, 0, 0, 0), clamped);

        var clampedFar = new ScreenshotNormalizedBox(0.2, 0.3, 1e308, 0.4).Clamped();
        Assert.True(double.IsFinite(clampedFar.Width) && clampedFar.MaxX <= 1.0 && clampedFar.Width > 0);

        var textBoxes = new List<ChatOcrTextBox>
        {
            new("NaNGhost", new ScreenshotNormalizedBox(double.NaN, 0.03, 0.20, 0.04)),
            new("85%", new ScreenshotNormalizedBox(0.30, 0.03, 0.10, 0.04)),
            new("[ \t14:35\t ]", new ScreenshotNormalizedBox(0.45, 0.03, 0.14, 0.04)),
            new("[ \tBack\t ]", new ScreenshotNormalizedBox(0.15, 0.03, 0.10, 0.04)),
            new("+5%", new ScreenshotNormalizedBox(0.62, 0.03, 0.10, 0.04)),
            new("-5%", new ScreenshotNormalizedBox(0.74, 0.03, 0.10, 0.04)),
        };

        var redactions = ChatPrivacyRedactionPolicy.PlanRedactions(
            faces: [new ScreenshotNormalizedBox(double.NaN, double.PositiveInfinity, 0.05, 0.05)],
            avatarCandidates: [],
            textBoxes: textBoxes);

        Assert.Contains(redactions, r => r.MinX >= 0.60 && r.MaxX <= 0.74);
        Assert.Contains(redactions, r => r.MinX >= 0.72 && r.MaxX <= 0.86);
        Assert.DoesNotContain(redactions, r => r.MinX >= 0.28 && r.MaxX <= 0.42);
        Assert.DoesNotContain(redactions, r => r.MinX >= 0.43 && r.MaxX <= 0.60);
        Assert.DoesNotContain(redactions, r => r.MinX >= 0.13 && r.MaxX <= 0.27);
    }
}
