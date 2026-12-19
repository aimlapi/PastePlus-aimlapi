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
}
