using PastePlus.Core.Services;

namespace PastePlus.Tests;

public sealed class Wave3CoreTests
{
    [Fact]
    public void LooksLikeTableDetectsSpatialAndDelimitedTablesButRejectsProseAndCode()
    {
        var spatialTable = new List<StructuredOcrBlock>
        {
            new("Name", 0.10, 0.10, 0.12, 0.03),
            new("Role", 0.42, 0.10, 0.12, 0.03),
            new("Alice", 0.10, 0.16, 0.12, 0.03),
            new("Engineer", 0.42, 0.16, 0.18, 0.03),
        };
        Assert.True(StructuredOcrFormatter.LooksLikeTable(spatialTable));

        var tabLines = new List<StructuredOcrBlock>
        {
            new("Key\tValue", 0.10, 0.10, 0.50, 0.03),
            new("Mode\tFast", 0.10, 0.16, 0.50, 0.03),
        };
        Assert.True(StructuredOcrFormatter.LooksLikeTable(tabLines));

        var multiSpaceLines = new List<StructuredOcrBlock>
        {
            new("Service    Status", 0.10, 0.10, 0.50, 0.03),
            new("Worker     Healthy", 0.10, 0.16, 0.50, 0.03),
        };
        Assert.True(StructuredOcrFormatter.LooksLikeTable(multiSpaceLines));

        var pipeLines = new List<StructuredOcrBlock>
        {
            new("| ColA | ColB |", 0.10, 0.10, 0.50, 0.03),
            new("| Val1 | Val2 |", 0.10, 0.16, 0.50, 0.03),
        };
        Assert.True(StructuredOcrFormatter.LooksLikeTable(pipeLines));

        var indentedCode = new List<StructuredOcrBlock>
        {
            new("  let alpha = 1", 0.10, 0.10, 0.40, 0.03),
            new("    let beta = 2", 0.10, 0.16, 0.40, 0.03),
        };
        Assert.False(StructuredOcrFormatter.LooksLikeTable(indentedCode));

        var singleColumnProse = new List<StructuredOcrBlock>
        {
            new("Hello world from PastePlus.", 0.10, 0.10, 0.50, 0.03),
            new("Another regular sentence line.", 0.10, 0.16, 0.50, 0.03),
        };
        Assert.False(StructuredOcrFormatter.LooksLikeTable(singleColumnProse));
    }

    [Fact]
    public void FormatTableHandlesSparseMiddleCellsInMarkdownTsvAndCsvWithRfc4180Quoting()
    {
        var blocks = new List<StructuredOcrBlock>
        {
            new("Name", 0.10, 0.10, 0.10, 0.03),
            new("Notes", 0.40, 0.10, 0.14, 0.03),
            new("City", 0.72, 0.10, 0.10, 0.03),

            new("Alice, Jr.", 0.10, 0.16, 0.16, 0.03),
            new("Uses \"A|B\"", 0.40, 0.16, 0.18, 0.03),
            new("Tokyo", 0.72, 0.16, 0.12, 0.03),

            // Sparse row missing middle column ("Notes")
            new("Bob", 0.10, 0.22, 0.08, 0.03),
            new("London", 0.72, 0.22, 0.14, 0.03),
        };

        var markdown = StructuredOcrFormatter.FormatTable(blocks, StructuredTableFormat.Markdown);
        Assert.Equal(
            """
            | Name | Notes | City |
            | --- | --- | --- |
            | Alice, Jr. | Uses "A\|B" | Tokyo |
            | Bob |  | London |
            """.Replace("\r\n", "\n"),
            markdown);

        var tsv = StructuredOcrFormatter.FormatTable(blocks, StructuredTableFormat.Tsv);
        Assert.Equal(
            "Name\tNotes\tCity\nAlice, Jr.\tUses \"A|B\"\tTokyo\nBob\t\tLondon",
            tsv);

        var csv = StructuredOcrFormatter.FormatTable(blocks, StructuredTableFormat.Csv);
        Assert.Equal(
            "Name,Notes,City\n\"Alice, Jr.\",\"Uses \"\"A|B\"\"\",Tokyo\nBob,,London",
            csv);
    }

    [Fact]
    public void FormatTableSplitsSingleMultiColumnBlocksWithTabsAndMultiSpaces()
    {
        var tabBlocks = new List<StructuredOcrBlock>
        {
            new("Item\tQty\tPrice", 0.10, 0.10, 0.70, 0.03),
            new("Pen\t\t$2", 0.10, 0.16, 0.70, 0.03),
        };
        Assert.Equal(
            "Item\tQty\tPrice\nPen\t\t$2",
            StructuredOcrFormatter.FormatTable(tabBlocks, StructuredTableFormat.Tsv));

        var spaceBlocks = new List<StructuredOcrBlock>
        {
            new("Name      Role        City", 0.10, 0.10, 0.70, 0.03),
            new("Alice     Engineer    NYC", 0.10, 0.16, 0.70, 0.03),
            new("Bob                   LA", 0.10, 0.22, 0.70, 0.03),
        };
        Assert.Equal(
            "Name\tRole\tCity\nAlice\tEngineer\tNYC\nBob\t\tLA",
            StructuredOcrFormatter.FormatTable(spaceBlocks, StructuredTableFormat.Tsv));
    }

    [Fact]
    public void FormatCodeStripsGutterAndInlineLineNumbersAndPreservesIndentationSteps()
    {
        // Char width is 0.01 (e.g., "func f() {" has 10 chars and width 0.10).
        // Indent +0.02 => 2 spaces, +0.04 => 4 spaces.
        var gutterBlocks = new List<StructuredOcrBlock>
        {
            new("1", 0.04, 0.10, 0.01, 0.03),
            new("if (ok) {", 0.10, 0.10, 0.09, 0.03),

            new("2", 0.04, 0.15, 0.01, 0.03),
            new("if (ready) {", 0.12, 0.15, 0.12, 0.03),

            new("3", 0.04, 0.20, 0.01, 0.03),
            new("return 42;", 0.14, 0.20, 0.10, 0.03),

            new("4", 0.04, 0.25, 0.01, 0.03),
            new("}", 0.12, 0.25, 0.01, 0.03),

            new("5", 0.04, 0.30, 0.01, 0.03),
            new("}", 0.10, 0.30, 0.01, 0.03),
        };

        var formattedGutter = StructuredOcrFormatter.FormatCode(gutterBlocks);
        Assert.Equal(
            """
            if (ok) {
              if (ready) {
                return 42;
              }
            }
            """.Replace("\r\n", "\n"),
            formattedGutter);

        var inlineDelimited = new List<StructuredOcrBlock>
        {
            new("10 | func demo() {", 0.10, 0.10, 0.40, 0.03),
            new("11 |   let x = 1", 0.10, 0.15, 0.40, 0.03),
            new("12 |     return x", 0.10, 0.20, 0.40, 0.03),
            new("13 | }", 0.10, 0.25, 0.15, 0.03),
        };
        Assert.Equal(
            "func demo() {\n  let x = 1\n    return x\n}",
            StructuredOcrFormatter.FormatCode(inlineDelimited));

        var inlineColon = new List<StructuredOcrBlock>
        {
            new("1: alpha()", 0.10, 0.10, 0.30, 0.03),
            new("2:   beta()", 0.10, 0.15, 0.30, 0.03),
            new("3: gamma()", 0.10, 0.20, 0.30, 0.03),
        };
        Assert.Equal(
            "alpha()\n  beta()\ngamma()",
            StructuredOcrFormatter.FormatCode(inlineColon));
    }

    [Fact]
    public void FormatCodeLeavesNonCodeTextUntouched()
    {
        var prose = new List<StructuredOcrBlock>
        {
            new("PastePlus keeps screenshots organized.", 0.10, 0.10, 0.50, 0.03),
            new("100 + 200 equals three hundred.", 0.10, 0.15, 0.48, 0.03),
            new("Search history anytime locally.", 0.10, 0.20, 0.45, 0.03),
        };

        Assert.Equal(
            "PastePlus keeps screenshots organized.\n100 + 200 equals three hundred.\nSearch history anytime locally.",
            StructuredOcrFormatter.FormatCode(prose));

        var fewLines = new List<StructuredOcrBlock>
        {
            new("1 | first item", 0.10, 0.10, 0.30, 0.03),
            new("2 | second item", 0.10, 0.15, 0.30, 0.03),
        };
        Assert.Equal(
            "1 | first item\n2 | second item",
            StructuredOcrFormatter.FormatCode(fewLines));
    }

    [Fact]
    public void Wave3ScreenshotFramingAndTranslationProviderRoundTripThroughSettingsCodec()
    {
        var defaults = new PastePlus.Core.Settings.AppSettings();
        Assert.Equal("none", defaults.ScreenshotBackdropPreset);
        Assert.Equal("none", defaults.ScreenshotWindowChrome);
        Assert.Equal("", defaults.ScreenshotTranslationProviderID);

        var updated = new PastePlus.Core.Settings.AppSettings
        {
            ScreenshotBackdropPreset = "arcticAurora",
            ScreenshotWindowChrome = "macosDark",
            ScreenshotTranslationProviderID = "ep-deepseek",
        };
        var encoded = PastePlus.Core.Settings.SettingsCodec.Encode(updated);
        var decoded = PastePlus.Core.Settings.SettingsCodec.Decode(PastePlus.Core.Settings.SettingsCodec.Parse(encoded));

        Assert.Equal("arcticAurora", decoded.ScreenshotBackdropPreset);
        Assert.Equal("macosDark", decoded.ScreenshotWindowChrome);
        Assert.Equal("ep-deepseek", decoded.ScreenshotTranslationProviderID);
    }

    [Fact]
    public void StructuredOcrFormatterFiltersNonFiniteAndClampsExtremeCoordinates()
    {
        var tableBlocks = new List<StructuredOcrBlock>
        {
            new("ColA", 0.10, 0.10, 0.12, 0.03),
            new("ColB", 0.50, 0.10, 0.12, 0.03),
            new("Val1", 0.10, 0.16, 0.12, 0.03),
            new("Val2", 0.50, 0.16, 0.12, 0.03),
            new("NaNX", double.NaN, 0.16, 0.12, 0.03),
            new("InfW", 0.10, 0.22, double.PositiveInfinity, 0.03),
            new("NaNH", 0.50, 0.22, 0.12, double.NaN),
        };
        var csv = StructuredOcrFormatter.FormatTable(tableBlocks, StructuredTableFormat.Csv);
        Assert.DoesNotContain("NaNX", csv);
        Assert.DoesNotContain("InfW", csv);
        Assert.DoesNotContain("NaNH", csv);
        Assert.Contains("Val1,Val2", csv);

        var codeBlocks = new List<StructuredOcrBlock>
        {
            new("var a = 1;", 0.10, 0.10, 0.10, 0.03),
            new("var b = 2;", 1e6, 0.15, 0.10, 0.03),
            new("var c = 3;", 0.10, 0.20, 0.10, 0.03),
            new("bad", double.NaN, 0.25, 0.10, 0.03),
        };
        var formatted = StructuredOcrFormatter.FormatCode(codeBlocks);
        Assert.Contains("var b = 2;", formatted);
        Assert.DoesNotContain("bad", formatted);
        var lines = formatted.Split('\n');
        Assert.True(lines[1].Length <= 300);
    }
}
