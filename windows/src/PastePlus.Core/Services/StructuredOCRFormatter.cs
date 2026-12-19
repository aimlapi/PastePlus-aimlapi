using System.Text;

namespace PastePlus.Core.Services;

/// <summary>
/// A single OCR text observation with top-left normalized 0..1 coordinates.
/// </summary>
public readonly record struct StructuredOcrBlock(
    string Text,
    double X,
    double Y,
    double Width,
    double Height)
{
    internal double MinX => X;
    internal double MaxX => X + Math.Max(0, Width);
    internal double MidX => X + Math.Max(0, Width) * 0.5;
    internal double MinY => Y;
    internal double MaxY => Y + Math.Max(0, Height);
    internal double MidY => Y + Math.Max(0, Height) * 0.5;
}

/// <summary>
/// Output format for structured table OCR formatting.
/// </summary>
public enum StructuredTableFormat
{
    Markdown,
    Tsv,
    Csv,
}

/// <summary>
/// Pure spatial clustering and formatting utilities for structured OCR captures
/// (tables and source code blocks), aligned with macOS StructuredOCRFormatter.
/// </summary>
public static class StructuredOcrFormatter
{
    private const int MaxIndentSpaces = 256;
    private const int MaxGapSpaces = 256;

    private readonly record struct TableCell(
        string Text,
        double X,
        double Width,
        int? ExplicitCol)
    {
        public double MinX => X;
        public double MaxX => X + Math.Max(0, Width);
        public double MidX => X + Math.Max(0, Width) * 0.5;
    }

    private sealed class ColumnAnchor
    {
        public int Id { get; }
        public double AvgMinX { get; private set; }
        public double AvgMidX { get; private set; }
        public double AvgMaxX { get; private set; }
        public double BandMinX { get; private set; }
        public double BandMaxX { get; private set; }
        public int Count { get; private set; }
        public HashSet<int> RowIndices { get; }

        public ColumnAnchor(int id, TableCell seed, int rowIndex)
        {
            Id = id;
            AvgMinX = seed.MinX;
            AvgMidX = seed.MidX;
            AvgMaxX = seed.MaxX;
            BandMinX = seed.MinX;
            BandMaxX = seed.MaxX;
            Count = 1;
            RowIndices = [rowIndex];
        }

        public void Add(TableCell cell, int rowIndex)
        {
            var n = (double)Count;
            AvgMinX = (AvgMinX * n + cell.MinX) / (n + 1);
            AvgMidX = (AvgMidX * n + cell.MidX) / (n + 1);
            AvgMaxX = (AvgMaxX * n + cell.MaxX) / (n + 1);
            BandMinX = Math.Min(BandMinX, cell.MinX);
            BandMaxX = Math.Max(BandMaxX, cell.MaxX);
            Count++;
            RowIndices.Add(rowIndex);
        }
    }

    private readonly record struct LineNumberMatch(
        int Number,
        bool HasExplicitDelimiter,
        string Remainder);

    /// <summary>
    /// Clusters OCR blocks into visual rows sorted top-to-bottom, with each row sorted left-to-right.
    /// </summary>
    public static IReadOnlyList<IReadOnlyList<StructuredOcrBlock>> ClusterRows(
        IReadOnlyList<StructuredOcrBlock> blocks)
    {
        if (blocks.Count == 0)
            return [];

        var nonEmpty = new List<StructuredOcrBlock>(blocks.Count);
        foreach (var block in blocks)
        {
            if (!string.IsNullOrWhiteSpace(block.Text) && IsFiniteBox(block))
                nonEmpty.Add(block);
        }

        if (nonEmpty.Count == 0)
            return [];

        nonEmpty.Sort(static (lhs, rhs) =>
        {
            var midCmp = lhs.MidY.CompareTo(rhs.MidY);
            return midCmp != 0 ? midCmp : lhs.X.CompareTo(rhs.X);
        });

        var rows = new List<IReadOnlyList<StructuredOcrBlock>>();
        var currentRow = new List<StructuredOcrBlock> { nonEmpty[0] };
        var rowMidYSum = nonEmpty[0].MidY;
        var rowTop = nonEmpty[0].MinY;
        var rowBottom = nonEmpty[0].MaxY;
        var rowMinHeight = Math.Max(0, nonEmpty[0].Height);

        for (var i = 1; i < nonEmpty.Count; i++)
        {
            var block = nonEmpty[i];
            var bHeight = Math.Max(0, block.Height);
            var bMidY = block.MidY;
            var rowMidY = rowMidYSum / currentRow.Count;
            var minHeight = Math.Min(rowMinHeight, bHeight);
            var threshold = Math.Max(0.008, 0.55 * minHeight);
            var overlap = Math.Min(rowBottom, block.MaxY) - Math.Max(rowTop, block.MinY);
            var hasStrongOverlap = minHeight > 0 && overlap >= 0.55 * minHeight;

            if (Math.Abs(bMidY - rowMidY) <= threshold || hasStrongOverlap)
            {
                currentRow.Add(block);
                rowMidYSum += bMidY;
                rowTop = Math.Min(rowTop, block.MinY);
                rowBottom = Math.Max(rowBottom, block.MaxY);
                rowMinHeight = minHeight;
            }
            else
            {
                SortRowLeftToRight(currentRow);
                rows.Add(currentRow);
                currentRow = [block];
                rowMidYSum = bMidY;
                rowTop = block.MinY;
                rowBottom = block.MaxY;
                rowMinHeight = bHeight;
            }
        }

        SortRowLeftToRight(currentRow);
        rows.Add(currentRow);
        return rows;
    }

    /// <summary>
    /// Returns true when the OCR blocks appear to represent a multi-column table.
    /// </summary>
    public static bool LooksLikeTable(IReadOnlyList<StructuredOcrBlock> blocks)
    {
        var expanded = ExpandMultilineBlocks(blocks);
        var rows = ClusterRows(expanded);
        if (rows.Count < 2)
            return false;

        var multiCellRowCount = 0;
        foreach (var row in rows)
        {
            if (row.Count >= 2)
            {
                multiCellRowCount++;
                continue;
            }

            if (row.Count == 1 && HasColumnarSplit(row[0].Text))
                multiCellRowCount++;
        }

        return multiCellRowCount >= 2;
    }

    /// <summary>
    /// Formats clustered OCR blocks as Markdown GFM table, TSV, or RFC 4180 CSV.
    /// </summary>
    public static string FormatTable(
        IReadOnlyList<StructuredOcrBlock> blocks,
        StructuredTableFormat format)
    {
        var expanded = ExpandMultilineBlocks(blocks);
        var clustered = ClusterRows(expanded);
        if (clustered.Count == 0)
            return string.Empty;

        var parsedRows = new List<List<TableCell>>(clustered.Count);
        var allRowsUsedExplicitColumns = true;
        var rowHeights = new List<double>(clustered.Count);

        foreach (var row in clustered)
        {
            if (row.Count == 1 && IsMarkdownSeparatorLine(row[0].Text))
                continue;

            if (row.Count == 1 && TrySplitExplicitDelimiterRow(row[0], out var explicitCells))
            {
                parsedRows.Add(explicitCells);
                rowHeights.Add(Math.Max(0, row[0].Height));
                continue;
            }

            allRowsUsedExplicitColumns = false;
            var cells = new List<TableCell>();
            var heightSum = 0.0;

            foreach (var block in row)
            {
                heightSum += Math.Max(0, block.Height);
                if (TrySplitTabDelimiterRow(block, out var tabList))
                {
                    foreach (var c in tabList)
                        cells.Add(c with { ExplicitCol = null });
                }
                else if (TrySplitMultiSpaceCells(block, out var multiSpace))
                {
                    cells.AddRange(multiSpace);
                }
                else
                {
                    var trimmed = block.Text.Trim();
                    if (trimmed.Length > 0)
                        cells.Add(new TableCell(trimmed, block.X, Math.Max(0.001, block.Width), null));
                }
            }

            if (cells.Count > 0)
            {
                parsedRows.Add(cells);
                rowHeights.Add(heightSum / row.Count);
            }
        }

        if (parsedRows.Count == 0)
            return string.Empty;

        string[][] grid;
        if (allRowsUsedExplicitColumns)
        {
            var maxCols = 0;
            foreach (var row in parsedRows)
            {
                foreach (var cell in row)
                {
                    if (cell.ExplicitCol is int col && col + 1 > maxCols)
                        maxCols = col + 1;
                }
            }

            if (maxCols <= 0)
                return string.Empty;

            grid = new string[parsedRows.Count][];
            for (var r = 0; r < parsedRows.Count; r++)
            {
                var line = new string[maxCols];
                Array.Fill(line, string.Empty);
                foreach (var cell in parsedRows[r])
                {
                    if (cell.ExplicitCol is int col && col >= 0 && col < maxCols)
                        line[col] = cell.Text;
                }
                grid[r] = line;
            }
        }
        else
        {
            var typicalHeight = Median(rowHeights) ?? 0.02;
            grid = AlignRowsByCanonicalAnchors(parsedRows, typicalHeight);
        }

        if (grid.Length == 0 || grid[0].Length == 0)
            return string.Empty;

        return format switch
        {
            StructuredTableFormat.Markdown => RenderMarkdownTable(grid, grid[0].Length),
            StructuredTableFormat.Tsv => RenderTsvTable(grid),
            StructuredTableFormat.Csv => RenderCsvTable(grid),
            _ => string.Empty,
        };
    }

    /// <summary>
    /// Formats OCR blocks as source code, stripping line-number gutters or prefixes
    /// when detected on >= 50% of >= 3 non-empty lines and preserving indentation in steps of 2 spaces.
    /// </summary>
    public static string FormatCode(IReadOnlyList<StructuredOcrBlock> blocks)
    {
        var expanded = ExpandMultilineBlocks(blocks, preserveLeadingSpaces: true);
        var clustered = ClusterRows(expanded);
        if (clustered.Count == 0)
            return string.Empty;

        var rows = new List<List<StructuredOcrBlock>>(clustered.Count);
        foreach (var row in clustered)
            rows.Add([.. row]);

        HashSet<int>? strippedInlineIndices = null;
        if (rows.Count >= 3)
        {
            if (TryStripDedicatedGutter(rows, out var gutterStripped))
            {
                rows = gutterStripped;
            }
            else if (TryStripInlineLineNumbers(rows, out var inlineStripped, out var indices))
            {
                rows = inlineStripped;
                strippedInlineIndices = indices;
            }
        }

        var remainingBlocks = new List<StructuredOcrBlock>();
        foreach (var row in rows)
            remainingBlocks.AddRange(row);

        if (remainingBlocks.Count == 0)
        {
            return string.Join('\n', Enumerable.Repeat(string.Empty, rows.Count));
        }

        var minCodeX = double.MaxValue;
        foreach (var block in remainingBlocks)
        {
            if (block.X < minCodeX)
                minCodeX = block.X;
        }

        var charWidth = EstimateTypicalCharWidth(remainingBlocks);

        var baselineLeadingSpaces = 0;
        if (strippedInlineIndices is { Count: > 0 })
        {
            var minLead = int.MaxValue;
            var foundAny = false;
            foreach (var idx in strippedInlineIndices)
            {
                if (rows[idx].Count == 0) continue;
                var trimmedEnd = rows[idx][0].Text.TrimEnd();
                if (trimmedEnd.Length == 0) continue;
                var lead = CountLeadingSpaces(trimmedEnd);
                if (lead < minLead) minLead = lead;
                foundAny = true;
            }

            if (foundAny)
                baselineLeadingSpaces = minLead;
        }

        var sb = new StringBuilder();
        for (var rowIdx = 0; rowIdx < rows.Count; rowIdx++)
        {
            if (rowIdx > 0)
                sb.Append('\n');

            var row = rows[rowIdx];
            if (row.Count == 0)
                continue;

            var first = row[0];
            var deltaX = Math.Max(0, first.X - minCodeX);
            var rawSpaces = charWidth > 0 ? deltaX / charWidth : 0.0;
            var rawIndent = double.IsFinite(rawSpaces)
                ? Math.Round(rawSpaces / 2.0, MidpointRounding.AwayFromZero) * 2.0
                : 0.0;
            var spatialIndent = (int)Math.Clamp(rawIndent, 0.0, MaxIndentSpaces);

            var stripBaseline = strippedInlineIndices is not null && strippedInlineIndices.Contains(rowIdx)
                ? baselineLeadingSpaces
                : 0;
            var leadingInText = Math.Max(0, CountLeadingSpaces(first.Text) - stripBaseline);
            var totalIndent = Math.Clamp(spatialIndent + Math.Min(leadingInText, MaxIndentSpaces), 0, MaxIndentSpaces);

            if (totalIndent > 0)
                sb.Append(' ', totalIndent);

            sb.Append(first.Text.Trim());

            for (var i = 1; i < row.Count; i++)
            {
                var prev = row[i - 1];
                var curr = row[i];
                var gap = curr.X - prev.MaxX;
                if (gap > charWidth * 1.5)
                {
                    var rawGapSpaces = charWidth > 0 ? Math.Round(gap / charWidth, MidpointRounding.AwayFromZero) : 1.0;
                    var spaces = double.IsFinite(rawGapSpaces)
                        ? (int)Math.Clamp(rawGapSpaces, 1.0, MaxGapSpaces)
                        : 1;
                    sb.Append(' ', spaces);
                }
                else
                {
                    sb.Append(' ');
                }
                sb.Append(curr.Text.Trim());
            }
        }

        return sb.ToString();
    }

    private static void SortRowLeftToRight(List<StructuredOcrBlock> row)
    {
        row.Sort(static (lhs, rhs) =>
        {
            var xCmp = lhs.X.CompareTo(rhs.X);
            return xCmp != 0 ? xCmp : lhs.Y.CompareTo(rhs.Y);
        });
    }

    private static bool IsFiniteBox(StructuredOcrBlock block) =>
        double.IsFinite(block.X)
        && double.IsFinite(block.Y)
        && double.IsFinite(block.Width)
        && double.IsFinite(block.Height);

    private static List<StructuredOcrBlock> ExpandMultilineBlocks(
        IReadOnlyList<StructuredOcrBlock> blocks,
        bool preserveLeadingSpaces = false)
    {
        var result = new List<StructuredOcrBlock>(blocks.Count);
        foreach (var block in blocks)
        {
            if (!IsFiniteBox(block))
                continue;

            if (block.Text.IndexOfAny(['\n', '\r']) < 0)
            {
                result.Add(block);
                continue;
            }

            var normalized = block.Text.Replace("\r\n", "\n", StringComparison.Ordinal)
                                       .Replace('\r', '\n');
            var lines = normalized.Split('\n');
            var count = Math.Max(1, lines.Length);
            var stepY = Math.Max(0, block.Height) / count;

            for (var i = 0; i < lines.Length; i++)
            {
                var lineText = lines[i];
                var isEmpty = preserveLeadingSpaces
                    ? IsOnlySpacesOrTabs(lineText)
                    : string.IsNullOrWhiteSpace(lineText);
                if (isEmpty)
                    continue;

                result.Add(new StructuredOcrBlock(
                    lineText,
                    block.X,
                    block.Y + i * stepY,
                    block.Width,
                    stepY > 0 ? stepY : block.Height));
            }
        }
        return result;
    }

    private static bool IsOnlySpacesOrTabs(string text)
    {
        foreach (var ch in text)
        {
            if (ch != ' ' && ch != '\t')
                return false;
        }
        return true;
    }

    private static bool HasColumnarSplit(string text)
    {
        var trimmed = text.Trim();
        if (trimmed.Length == 0)
            return false;

        if (trimmed.Contains('\t'))
            return trimmed.Split('\t').Length >= 2;

        if (trimmed.Contains('|') && !trimmed.Contains("||", StringComparison.Ordinal))
        {
            var parts = SplitPipeTokens(trimmed);
            if (parts.Count >= 2)
                return true;
        }

        return ContainsRunOfSpaces(trimmed, 2);
    }

    private static bool ContainsRunOfSpaces(string text, int minSpaces)
    {
        var run = 0;
        foreach (var ch in text)
        {
            if (ch == ' ')
            {
                run++;
                if (run >= minSpaces)
                    return true;
            }
            else
            {
                run = 0;
            }
        }
        return false;
    }

    private static bool TrySplitTabDelimiterRow(
        StructuredOcrBlock block,
        out List<TableCell> cells)
    {
        if (block.Text.Contains('\t'))
        {
            var parts = block.Text.Split('\t');
            if (parts.Length >= 2)
            {
                var slotWidth = Math.Max(0.001, Math.Max(0, block.Width) / parts.Length);
                cells = new List<TableCell>(parts.Length);
                for (var i = 0; i < parts.Length; i++)
                {
                    cells.Add(new TableCell(
                        parts[i].Trim(),
                        block.X + i * slotWidth,
                        slotWidth,
                        i));
                }
                return true;
            }
        }

        cells = [];
        return false;
    }

    private static bool TrySplitExplicitDelimiterRow(
        StructuredOcrBlock block,
        out List<TableCell> cells)
    {
        if (TrySplitTabDelimiterRow(block, out cells))
            return true;

        var trimmed = block.Text.Trim();
        var looksLikePipeRow = trimmed.StartsWith('|')
            || trimmed.EndsWith('|')
            || trimmed.Contains(" | ", StringComparison.Ordinal);
        if (looksLikePipeRow && !trimmed.Contains("||", StringComparison.Ordinal))
        {
            var parts = SplitPipeTokens(trimmed);
            if (parts.Count >= 2)
            {
                var slotWidth = Math.Max(0.001, Math.Max(0, block.Width) / parts.Count);
                cells = new List<TableCell>(parts.Count);
                for (var i = 0; i < parts.Count; i++)
                {
                    cells.Add(new TableCell(
                        parts[i],
                        block.X + i * slotWidth,
                        slotWidth,
                        i));
                }
                return true;
            }
        }

        cells = [];
        return false;
    }

    private static List<string> SplitPipeTokens(string trimmed)
    {
        var split = trimmed.Split('|');
        var start = trimmed.StartsWith('|') ? 1 : 0;
        var end = trimmed.EndsWith('|') ? split.Length - 1 : split.Length;
        var result = new List<string>(Math.Max(0, end - start));
        for (var i = start; i < end; i++)
            result.Add(split[i].Trim());
        return result;
    }

    private static bool IsMarkdownSeparatorLine(string text)
    {
        var trimmed = text.Trim();
        if (!trimmed.Contains('|') || !trimmed.Contains('-'))
            return false;

        var parts = SplitPipeTokens(trimmed);
        if (parts.Count == 0)
            return false;

        foreach (var part in parts)
        {
            var hasDash = false;
            foreach (var ch in part)
            {
                if (ch == '-')
                {
                    hasDash = true;
                }
                else if (ch != ':' && ch != ' ')
                {
                    return false;
                }
            }
            if (!hasDash)
                return false;
        }
        return true;
    }

    private static bool TrySplitMultiSpaceCells(
        StructuredOcrBlock block,
        out List<TableCell> cells)
    {
        var trimmed = block.Text.Trim();
        if (!ContainsRunOfSpaces(trimmed, 2))
        {
            cells = [];
            return false;
        }

        var text = block.Text;
        var totalCount = Math.Max(1, text.Length);
        var blockWidth = Math.Max(0.001, block.Width);

        cells = [];
        var idx = 0;
        while (idx < text.Length)
        {
            while (idx < text.Length && char.IsWhiteSpace(text[idx]))
                idx++;

            if (idx >= text.Length)
                break;

            var segStart = idx;
            var segEnd = idx;
            while (idx < text.Length)
            {
                if (text[idx] == ' ')
                {
                    var spaceEnd = idx;
                    while (spaceEnd < text.Length && text[spaceEnd] == ' ')
                        spaceEnd++;

                    if (spaceEnd - idx >= 2)
                        break;

                    idx = spaceEnd;
                }
                else
                {
                    segEnd = idx + 1;
                    idx++;
                }
            }

            if (segEnd > segStart)
            {
                var segText = text[segStart..segEnd].Trim();
                if (segText.Length > 0)
                {
                    var segX = block.X + blockWidth * ((double)segStart / totalCount);
                    var segWidth = Math.Max(0.001, blockWidth * ((double)(segEnd - segStart) / totalCount));
                    cells.Add(new TableCell(segText, segX, segWidth, null));
                }
            }
        }

        return cells.Count >= 2;
    }

    private static string[][] AlignRowsByCanonicalAnchors(
        List<List<TableCell>> rows,
        double typicalHeight)
    {
        var tolerance = Math.Max(0.025, typicalHeight * 0.9);
        var anchors = new List<ColumnAnchor>();
        var nextAnchorId = 0;
        var assignments = new List<(int AnchorId, string Text)>[rows.Count];
        for (var i = 0; i < rows.Count; i++)
            assignments[i] = [];

        var processingOrder = new int[rows.Count];
        for (var i = 0; i < rows.Count; i++)
            processingOrder[i] = i;

        Array.Sort(processingOrder, (lhs, rhs) =>
        {
            var countCmp = rows[rhs].Count.CompareTo(rows[lhs].Count);
            return countCmp != 0 ? countCmp : lhs.CompareTo(rhs);
        });

        foreach (var rowIndex in processingOrder)
        {
            var sortedCells = new List<TableCell>(rows[rowIndex]);
            sortedCells.Sort(static (a, b) => a.MinX.CompareTo(b.MinX));

            var minAllowedAnchorPos = 0;
            foreach (var cell in sortedCells)
            {
                var bestPos = -1;
                var bestHasOverlap = false;
                var bestOverlap = 0.0;
                var bestDistance = double.MaxValue;

                for (var pos = minAllowedAnchorPos; pos < anchors.Count; pos++)
                {
                    var anchor = anchors[pos];
                    if (anchor.RowIndices.Contains(rowIndex))
                        continue;

                    var overlap = Math.Min(cell.MaxX, anchor.BandMaxX) - Math.Max(cell.MinX, anchor.BandMinX);
                    var leftDiff = Math.Abs(cell.MinX - anchor.AvgMinX);
                    var midDiff = Math.Abs(cell.MidX - anchor.AvgMidX);
                    var rightDiff = Math.Abs(cell.MaxX - anchor.AvgMaxX);
                    var minEdgeDist = Math.Min(leftDiff, Math.Min(midDiff, rightDiff));

                    if (overlap <= 0 && minEdgeDist > tolerance)
                        continue;

                    var hasOverlap = overlap > 0;
                    if (bestPos < 0)
                    {
                        bestPos = pos;
                        bestHasOverlap = hasOverlap;
                        bestOverlap = overlap;
                        bestDistance = minEdgeDist;
                    }
                    else if (hasOverlap && !bestHasOverlap)
                    {
                        bestPos = pos;
                        bestHasOverlap = true;
                        bestOverlap = overlap;
                        bestDistance = minEdgeDist;
                    }
                    else if (hasOverlap && bestHasOverlap)
                    {
                        if (overlap > bestOverlap || (overlap == bestOverlap && minEdgeDist < bestDistance))
                        {
                            bestPos = pos;
                            bestOverlap = overlap;
                            bestDistance = minEdgeDist;
                        }
                    }
                    else if (!hasOverlap && !bestHasOverlap && minEdgeDist < bestDistance)
                    {
                        bestPos = pos;
                        bestDistance = minEdgeDist;
                    }
                }

                if (bestPos >= 0)
                {
                    anchors[bestPos].Add(cell, rowIndex);
                    assignments[rowIndex].Add((anchors[bestPos].Id, cell.Text));
                    minAllowedAnchorPos = bestPos + 1;
                }
                else
                {
                    var newAnchor = new ColumnAnchor(nextAnchorId++, cell, rowIndex);
                    anchors.Add(newAnchor);
                    anchors.Sort(static (a, b) =>
                    {
                        var midCmp = a.AvgMidX.CompareTo(b.AvgMidX);
                        return midCmp != 0 ? midCmp : a.AvgMinX.CompareTo(b.AvgMinX);
                    });
                    var insertedPos = anchors.FindIndex(a => a.Id == newAnchor.Id);
                    assignments[rowIndex].Add((newAnchor.Id, cell.Text));
                    minAllowedAnchorPos = (insertedPos >= 0 ? insertedPos : anchors.Count - 1) + 1;
                }
            }
        }

        anchors.Sort(static (a, b) =>
        {
            var midCmp = a.AvgMidX.CompareTo(b.AvgMidX);
            return midCmp != 0 ? midCmp : a.AvgMinX.CompareTo(b.AvgMinX);
        });

        var idToColumnIndex = new Dictionary<int, int>(anchors.Count);
        for (var col = 0; col < anchors.Count; col++)
            idToColumnIndex[anchors[col].Id] = col;

        var colCount = anchors.Count;
        var grid = new string[rows.Count][];
        for (var r = 0; r < rows.Count; r++)
        {
            var rowValues = new string[colCount];
            Array.Fill(rowValues, string.Empty);
            foreach (var (anchorId, text) in assignments[r])
            {
                if (idToColumnIndex.TryGetValue(anchorId, out var colIdx))
                {
                    rowValues[colIdx] = rowValues[colIdx].Length == 0
                        ? text
                        : string.Concat(rowValues[colIdx], " ", text);
                }
            }
            grid[r] = rowValues;
        }
        return grid;
    }

    private static string RenderMarkdownTable(string[][] grid, int columnCount)
    {
        var sb = new StringBuilder();
        AppendMarkdownRow(sb, grid[0]);
        sb.Append('\n');
        sb.Append('|');
        for (var c = 0; c < columnCount; c++)
            sb.Append(" --- |");

        for (var r = 1; r < grid.Length; r++)
        {
            sb.Append('\n');
            AppendMarkdownRow(sb, grid[r]);
        }
        return sb.ToString();
    }

    private static void AppendMarkdownRow(StringBuilder sb, string[] row)
    {
        sb.Append("| ");
        for (var c = 0; c < row.Length; c++)
        {
            if (c > 0)
                sb.Append(" | ");

            var cell = row[c]
                .Replace("\r\n", " ", StringComparison.Ordinal)
                .Replace('\n', ' ')
                .Replace('\r', ' ')
                .Replace("|", "\\|", StringComparison.Ordinal);
            sb.Append(cell);
        }
        sb.Append(" |");
    }

    private static string RenderTsvTable(string[][] grid)
    {
        var sb = new StringBuilder();
        for (var r = 0; r < grid.Length; r++)
        {
            if (r > 0)
                sb.Append('\n');

            var row = grid[r];
            for (var c = 0; c < row.Length; c++)
            {
                if (c > 0)
                    sb.Append('\t');

                var cell = row[c]
                    .Replace('\t', ' ')
                    .Replace("\r\n", " ", StringComparison.Ordinal)
                    .Replace('\n', ' ')
                    .Replace('\r', ' ');
                sb.Append(cell);
            }
        }
        return sb.ToString();
    }

    private static string RenderCsvTable(string[][] grid)
    {
        var sb = new StringBuilder();
        for (var r = 0; r < grid.Length; r++)
        {
            if (r > 0)
                sb.Append('\n');

            var row = grid[r];
            for (var c = 0; c < row.Length; c++)
            {
                if (c > 0)
                    sb.Append(',');

                var cell = row[c];
                if (cell.IndexOfAny([',', '"', '\n', '\r']) >= 0)
                {
                    sb.Append('"');
                    sb.Append(cell.Replace("\"", "\"\"", StringComparison.Ordinal));
                    sb.Append('"');
                }
                else
                {
                    sb.Append(cell);
                }
            }
        }
        return sb.ToString();
    }

    private static bool TryStripDedicatedGutter(
        List<List<StructuredOcrBlock>> rows,
        out List<List<StructuredOcrBlock>> stripped)
    {
        var gutterCandidates = new List<(StructuredOcrBlock Gutter, double CodeX)>();
        foreach (var row in rows)
        {
            if (row.Count < 2)
                continue;

            var first = row[0];
            var second = row[1];
            if (IsStandaloneLineNumberToken(first.Text) && first.MaxX <= second.MinX + 0.015)
                gutterCandidates.Add((first, second.MinX));
        }

        if (gutterCandidates.Count * 2 < rows.Count)
        {
            stripped = rows;
            return false;
        }

        var gutterMinX = double.MaxValue;
        var gutterMaxX = double.MinValue;
        var codeMinX = double.MaxValue;
        foreach (var (gutter, codeX) in gutterCandidates)
        {
            if (gutter.MinX < gutterMinX) gutterMinX = gutter.MinX;
            if (gutter.MaxX > gutterMaxX) gutterMaxX = gutter.MaxX;
            if (codeX < codeMinX) codeMinX = codeX;
        }

        if (gutterMaxX > codeMinX + 0.02 || gutterMaxX - gutterMinX > 0.14)
        {
            stripped = rows;
            return false;
        }

        stripped = new List<List<StructuredOcrBlock>>(rows.Count);
        foreach (var row in rows)
        {
            if (row.Count > 0 &&
                IsStandaloneLineNumberToken(row[0].Text) &&
                row[0].MinX >= gutterMinX - 0.02 &&
                row[0].MaxX <= gutterMaxX + 0.02)
            {
                stripped.Add(row.Count > 1 ? row.GetRange(1, row.Count - 1) : []);
            }
            else
            {
                stripped.Add(row);
            }
        }
        return true;
    }

    private static bool TryStripInlineLineNumbers(
        List<List<StructuredOcrBlock>> rows,
        out List<List<StructuredOcrBlock>> stripped,
        out HashSet<int> strippedIndices)
    {
        var matches = new Dictionary<int, LineNumberMatch>();
        var explicitDelimiterCount = 0;

        for (var i = 0; i < rows.Count; i++)
        {
            var row = rows[i];
            if (row.Count == 0)
                continue;

            if (TryParseLeadingLineNumberPrefix(row[0].Text, out var match))
            {
                matches[i] = match;
                if (match.HasExplicitDelimiter)
                    explicitDelimiterCount++;
            }
        }

        if (matches.Count * 2 < rows.Count)
        {
            stripped = rows;
            strippedIndices = [];
            return false;
        }

        if (explicitDelimiterCount == 0)
        {
            var orderedNumbers = new List<int>(matches.Count);
            for (var i = 0; i < rows.Count; i++)
            {
                if (matches.TryGetValue(i, out var match))
                    orderedNumbers.Add(match.Number);
            }
            if (!IsPlausibleLineNumberSequence(orderedNumbers))
            {
                stripped = rows;
                strippedIndices = [];
                return false;
            }
        }

        stripped = new List<List<StructuredOcrBlock>>(rows.Count);
        strippedIndices = [];
        for (var i = 0; i < rows.Count; i++)
        {
            var row = rows[i];
            if (!matches.TryGetValue(i, out var match))
            {
                stripped.Add(row);
                continue;
            }

            var original = row[0];
            if (string.IsNullOrWhiteSpace(match.Remainder) && row.Count > 1)
            {
                stripped.Add(row.GetRange(1, row.Count - 1));
            }
            else if (string.IsNullOrWhiteSpace(match.Remainder))
            {
                stripped.Add([]);
            }
            else
            {
                var updated = new List<StructuredOcrBlock>(row)
                {
                    [0] = original with { Text = match.Remainder },
                };
                stripped.Add(updated);
                strippedIndices.Add(i);
            }
        }
        return true;
    }

    private static bool IsStandaloneLineNumberToken(string text)
    {
        var span = text.AsSpan().Trim();
        if (span.IsEmpty)
            return false;

        var last = span[^1];
        if (last is '|' or '│' or ':')
            span = span[..^1].TrimEnd();

        if (span.IsEmpty || span.Length > 6)
            return false;

        foreach (var ch in span)
        {
            if (ch < '0' || ch > '9')
                return false;
        }
        return true;
    }

    private static bool TryParseLeadingLineNumberPrefix(string text, out LineNumberMatch match)
    {
        var i = 0;
        while (i < text.Length && text[i] == ' ')
            i++;

        var digitStart = i;
        while (i < text.Length && text[i] >= '0' && text[i] <= '9' && (i - digitStart) < 6)
            i++;

        if (i == digitStart || !int.TryParse(text.AsSpan(digitStart, i - digitStart), out var number))
        {
            match = default;
            return false;
        }

        var j = i;
        while (j < text.Length && text[j] == ' ')
            j++;

        if (j < text.Length && text[j] is '|' or '│' or ':')
        {
            match = new LineNumberMatch(number, true, text[(j + 1)..]);
            return true;
        }

        if (j > i)
        {
            var remainder = text[i..];
            var trimmed = remainder.AsSpan().TrimStart();
            if (!trimmed.IsEmpty && "+-*/%=<>.,".Contains(trimmed[0]))
            {
                match = default;
                return false;
            }
            match = new LineNumberMatch(number, false, remainder);
            return true;
        }

        match = default;
        return false;
    }

    private static bool IsPlausibleLineNumberSequence(List<int> numbers)
    {
        if (numbers.Count < 2)
            return false;

        var ascendingPairs = 0;
        var totalPairs = 0;
        for (var i = 1; i < numbers.Count; i++)
        {
            totalPairs++;
            if (numbers[i] > numbers[i - 1] && numbers[i] - numbers[i - 1] <= 50)
                ascendingPairs++;
        }
        return totalPairs > 0 && ascendingPairs * 2 >= totalPairs;
    }

    private static double EstimateTypicalCharWidth(List<StructuredOcrBlock> blocks)
    {
        var samples = new List<double>();
        foreach (var block in blocks)
        {
            var trimmed = block.Text.Trim();
            if (trimmed.Length >= 2 && block.Width > 0)
                samples.Add(block.Width / trimmed.Length);
        }

        if (Median(samples) is double med)
            return Math.Max(0.002, med);

        var heights = new List<double>();
        foreach (var block in blocks)
        {
            if (block.Height > 0)
                heights.Add(block.Height);
        }

        if (Median(heights) is double medHeight)
            return Math.Max(0.002, medHeight * 0.55);

        return 0.01;
    }

    private static double? Median(List<double> values)
    {
        if (values.Count == 0)
            return null;

        values.Sort();
        var mid = values.Count / 2;
        return values.Count % 2 == 0
            ? values[mid - 1] * 0.5 + values[mid] * 0.5
            : values[mid];
    }

    private static int CountLeadingSpaces(string text)
    {
        var count = 0;
        foreach (var ch in text)
        {
            if (ch == ' ')
                count++;
            else if (ch == '\t')
                count += 2;
            else
                break;
        }
        return count;
    }
}
