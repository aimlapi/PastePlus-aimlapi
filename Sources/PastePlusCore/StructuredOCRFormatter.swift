import Foundation

/// A single OCR text observation with top-left normalized `0...1` coordinates.
public struct StructuredOCRBlock: Equatable, Codable, Sendable {
    public var text: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    fileprivate var minX: Double { x }
    fileprivate var maxX: Double { x + max(0, width) }
    fileprivate var midX: Double { x + max(0, width) * 0.5 }
    fileprivate var minY: Double { y }
    fileprivate var maxY: Double { y + max(0, height) }
    fileprivate var midY: Double { y + max(0, height) * 0.5 }
}

/// Output format for structured table OCR formatting.
public enum StructuredTableFormat: String, Codable, CaseIterable, Sendable {
    case markdown
    case tsv
    case csv
}

/// Pure spatial clustering and formatting utilities for structured OCR captures
/// (tables and source code blocks).
public enum StructuredOCRFormatter {
    private struct TableCell {
        var text: String
        var x: Double
        var width: Double
        var explicitCol: Int?

        var minX: Double { x }
        var maxX: Double { x + max(0, width) }
        var midX: Double { x + max(0, width) * 0.5 }
    }

    private struct ColumnAnchor {
        let id: Int
        var avgMinX: Double
        var avgMidX: Double
        var avgMaxX: Double
        var bandMinX: Double
        var bandMaxX: Double
        var count: Int
        var rowIndices: Set<Int>

        mutating func add(_ cell: TableCell, rowIndex: Int) {
            let n = Double(count)
            avgMinX = (avgMinX * n + cell.minX) / (n + 1)
            avgMidX = (avgMidX * n + cell.midX) / (n + 1)
            avgMaxX = (avgMaxX * n + cell.maxX) / (n + 1)
            bandMinX = min(bandMinX, cell.minX)
            bandMaxX = max(bandMaxX, cell.maxX)
            count += 1
            rowIndices.insert(rowIndex)
        }
    }

    private struct LineNumberMatch {
        var number: Int
        var hasExplicitDelimiter: Bool
        var remainder: String
    }

    /// Clusters OCR blocks into visual rows sorted top-to-bottom, with each row sorted left-to-right.
    public static func clusterRows(_ blocks: [StructuredOCRBlock]) -> [[StructuredOCRBlock]] {
        let nonEmpty = sanitizeBlocks(blocks).filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !nonEmpty.isEmpty else { return [] }

        let sorted = nonEmpty.stableSorted { lhs, rhs in
            if lhs.midY != rhs.midY {
                return lhs.midY < rhs.midY
            }
            return lhs.x < rhs.x
        }

        var rows: [[StructuredOCRBlock]] = []
        var currentRow: [StructuredOCRBlock] = [sorted[0]]
        var rowMidYSum = sorted[0].midY
        var rowTop = sorted[0].minY
        var rowBottom = sorted[0].maxY
        var rowMinHeight = max(0, sorted[0].height)

        for block in sorted.dropFirst() {
            let bHeight = max(0, block.height)
            let bMidY = block.midY
            let rowMidY = rowMidYSum / Double(currentRow.count)
            let minHeight = min(rowMinHeight, bHeight)
            let threshold = max(0.008, 0.55 * minHeight)
            let overlap = min(rowBottom, block.maxY) - max(rowTop, block.minY)
            let hasStrongOverlap = minHeight > 0 && overlap >= 0.55 * minHeight

            if abs(bMidY - rowMidY) <= threshold || hasStrongOverlap {
                currentRow.append(block)
                rowMidYSum += bMidY
                rowTop = min(rowTop, block.minY)
                rowBottom = max(rowBottom, block.maxY)
                rowMinHeight = minHeight
            } else {
                rows.append(currentRow.stableSorted { lhs, rhs in
                    lhs.x != rhs.x ? lhs.x < rhs.x : lhs.y < rhs.y
                })
                currentRow = [block]
                rowMidYSum = bMidY
                rowTop = block.minY
                rowBottom = block.maxY
                rowMinHeight = bHeight
            }
        }

        rows.append(currentRow.stableSorted { lhs, rhs in
            lhs.x != rhs.x ? lhs.x < rhs.x : lhs.y < rhs.y
        })
        return rows
    }

    /// Returns `true` when the OCR blocks appear to represent a multi-column table.
    public static func looksLikeTable(_ blocks: [StructuredOCRBlock]) -> Bool {
        let expanded = expandMultilineBlocks(blocks)
        let rows = clusterRows(expanded)
        guard rows.count >= 2 else { return false }

        var multiCellRowCount = 0
        for row in rows {
            if row.count >= 2 {
                multiCellRowCount += 1
                continue
            }
            if let single = row.first, hasColumnarSplit(single.text) {
                multiCellRowCount += 1
            }
        }
        return multiCellRowCount >= 2
    }

    /// Formats clustered OCR blocks as Markdown GFM table, TSV, or RFC 4180 CSV.
    public static func formatTable(
        _ blocks: [StructuredOCRBlock],
        format: StructuredTableFormat
    ) -> String {
        let expanded = expandMultilineBlocks(blocks)
        let clustered = clusterRows(expanded)
        guard !clustered.isEmpty else { return "" }

        var parsedRows: [[TableCell]] = []
        var allRowsUsedExplicitColumns = true
        var rowHeights: [Double] = []

        for row in clustered {
            // Skip Markdown separator rows if OCR captured an existing Markdown table.
            if row.count == 1 && isMarkdownSeparatorLine(row[0].text) {
                continue
            }

            if row.count == 1, let explicitCells = splitExplicitDelimiterRow(row[0]) {
                parsedRows.append(explicitCells)
                rowHeights.append(max(0, row[0].height))
                continue
            }

            allRowsUsedExplicitColumns = false
            var cells: [TableCell] = []
            var heightSum = 0.0
            for block in row {
                heightSum += max(0, block.height)
                if let explicit = splitTabDelimiterRow(block) {
                    cells.append(contentsOf: explicit.map {
                        TableCell(text: $0.text, x: $0.x, width: $0.width, explicitCol: nil)
                    })
                } else if let multiSpace = splitMultiSpaceCells(block) {
                    cells.append(contentsOf: multiSpace)
                } else {
                    let trimmed = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        cells.append(TableCell(
                            text: trimmed,
                            x: block.x,
                            width: max(0.001, block.width),
                            explicitCol: nil
                        ))
                    }
                }
            }
            if !cells.isEmpty {
                parsedRows.append(cells)
                rowHeights.append(heightSum / Double(row.count))
            }
        }

        guard !parsedRows.isEmpty else { return "" }

        let grid: [[String]]
        if allRowsUsedExplicitColumns {
            let maxCols = parsedRows.map { row in
                (row.compactMap(\.explicitCol).max() ?? -1) + 1
            }.max() ?? 0
            guard maxCols > 0 else { return "" }
            grid = parsedRows.map { row in
                var line = Array(repeating: "", count: maxCols)
                for cell in row {
                    if let col = cell.explicitCol, col >= 0, col < maxCols {
                        line[col] = cell.text
                    }
                }
                return line
            }
        } else {
            grid = alignRowsByCanonicalAnchors(parsedRows, typicalHeight: median(rowHeights) ?? 0.02)
        }

        guard !grid.isEmpty, let columnCount = grid.first?.count, columnCount > 0 else {
            return ""
        }

        switch format {
        case .markdown:
            return renderMarkdownTable(grid, columnCount: columnCount)
        case .tsv:
            return renderTsvTable(grid)
        case .csv:
            return renderCsvTable(grid)
        }
    }

    /// Formats OCR blocks as source code, stripping line-number gutters or prefixes
    /// when detected on >= 50% of >= 3 non-empty lines and preserving indentation in steps of 2 spaces.
    public static func formatCode(_ blocks: [StructuredOCRBlock]) -> String {
        let expanded = expandMultilineBlocks(blocks, preserveLeadingSpaces: true)
        var rows = clusterRows(expanded)
        guard !rows.isEmpty else { return "" }

        var strippedInlineIndices: Set<Int> = []
        if rows.count >= 3 {
            if let stripped = tryStripDedicatedGutter(rows) {
                rows = stripped
            } else if let (stripped, indices) = tryStripInlineLineNumbers(rows) {
                rows = stripped
                strippedInlineIndices = indices
            }
        }

        let remainingBlocks = rows.flatMap { $0 }
        guard !remainingBlocks.isEmpty else {
            return rows.map { _ in "" }.joined(separator: "\n")
        }

        let minCodeX = remainingBlocks.map(\.x).min() ?? 0
        let charWidth = estimateTypicalCharWidth(remainingBlocks)

        // When inline line numbers were stripped, normalize any common separator space after
        // the delimiter while retaining relative leading indentation.
        var baselineLeadingSpaces = 0
        if !strippedInlineIndices.isEmpty {
            let strippedTexts = strippedInlineIndices.compactMap { idx -> String? in
                guard let first = rows[idx].first else { return nil }
                let trimmedEnd = trimTrailingWhitespace(first.text)
                return trimmedEnd.isEmpty ? nil : trimmedEnd
            }
            if !strippedTexts.isEmpty {
                baselineLeadingSpaces = strippedTexts.map(countLeadingSpaces).min() ?? 0
            }
        }

        var outputLines: [String] = []
        outputLines.reserveCapacity(rows.count)

        for (rowIdx, row) in rows.enumerated() {
            guard !row.isEmpty else {
                outputLines.append("")
                continue
            }

            let first = row[0]
            let deltaX = max(0, first.x - minCodeX)
            let rawSpaces = min(deltaX / charWidth, 1000)
            let spatialIndent = rawSpaces.isFinite ? Int((rawSpaces / 2.0).rounded()) * 2 : 0

            let stripBaseline = strippedInlineIndices.contains(rowIdx) ? baselineLeadingSpaces : 0
            let leadingInText = max(0, countLeadingSpaces(first.text) - stripBaseline)
            let totalIndent = max(0, spatialIndent) + leadingInText

            var line = String(repeating: " ", count: totalIndent)
            line += trimLeadingAndTrailingSpaces(first.text)

            for idx in 1..<row.count {
                let prev = row[idx - 1]
                let curr = row[idx]
                let gap = curr.x - prev.maxX
                if gap > charWidth * 1.5 {
                    let rawGapSpaces = min(gap / charWidth, 1000)
                    let spaces = rawGapSpaces.isFinite ? max(1, Int(rawGapSpaces.rounded())) : 1
                    line += String(repeating: " ", count: spaces)
                } else {
                    line += " "
                }
                line += trimLeadingAndTrailingSpaces(curr.text)
            }

            outputLines.append(line)
        }

        return outputLines.joined(separator: "\n")
    }

    // MARK: - Multiline & Table Helpers

    private static func sanitizeBlocks(_ blocks: [StructuredOCRBlock]) -> [StructuredOCRBlock] {
        blocks.compactMap { block in
            guard block.x.isFinite, block.y.isFinite else { return nil }
            let safeWidth = block.width.isFinite ? max(0, block.width) : 0
            let safeHeight = block.height.isFinite ? max(0, block.height) : 0
            return StructuredOCRBlock(
                text: block.text,
                x: block.x,
                y: block.y,
                width: safeWidth,
                height: safeHeight
            )
        }
    }

    private static func expandMultilineBlocks(
        _ blocks: [StructuredOCRBlock],
        preserveLeadingSpaces: Bool = false
    ) -> [StructuredOCRBlock] {
        let sanitized = sanitizeBlocks(blocks)
        var result: [StructuredOCRBlock] = []
        result.reserveCapacity(sanitized.count)

        for block in sanitized {
            if !block.text.contains("\n") && !block.text.contains("\r") {
                result.append(block)
                continue
            }
            let normalized = block.text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
            let count = max(1, lines.count)
            let stepY = max(0, block.height) / Double(count)
            for (idx, rawLine) in lines.enumerated() {
                let lineText = String(rawLine)
                let checkEmpty = preserveLeadingSpaces
                    ? lineText.trimmingCharacters(in: .whitespaces).isEmpty
                    : lineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                guard !checkEmpty else { continue }
                result.append(StructuredOCRBlock(
                    text: lineText,
                    x: block.x,
                    y: block.y + Double(idx) * stepY,
                    width: block.width,
                    height: stepY > 0 ? stepY : block.height
                ))
            }
        }
        return result
    }

    private static func hasColumnarSplit(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.contains("\t") {
            return trimmed.split(separator: "\t", omittingEmptySubsequences: false).count >= 2
        }

        if trimmed.contains("|") && !trimmed.contains("||") {
            let parts = splitPipeTokens(trimmed)
            if parts.count >= 2 {
                return true
            }
        }

        return containsRunOfSpaces(trimmed, minSpaces: 2)
    }

    private static func containsRunOfSpaces(_ text: String, minSpaces: Int) -> Bool {
        var run = 0
        for scalar in text.unicodeScalars {
            if scalar == " " {
                run += 1
                if run >= minSpaces { return true }
            } else {
                run = 0
            }
        }
        return false
    }

    private static func splitTabDelimiterRow(_ block: StructuredOCRBlock) -> [TableCell]? {
        let text = block.text
        guard text.contains("\t") else { return nil }
        let parts = text.split(separator: "\t", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        let slotWidth = max(0.001, max(0, block.width) / Double(parts.count))
        return parts.enumerated().map { idx, part in
            TableCell(
                text: String(part).trimmingCharacters(in: .whitespacesAndNewlines),
                x: block.x + Double(idx) * slotWidth,
                width: slotWidth,
                explicitCol: idx
            )
        }
    }

    private static func splitExplicitDelimiterRow(_ block: StructuredOCRBlock) -> [TableCell]? {
        if let tabCells = splitTabDelimiterRow(block) {
            return tabCells
        }

        let trimmed = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikePipeRow = trimmed.hasPrefix("|")
            || trimmed.hasSuffix("|")
            || trimmed.contains(" | ")
        if looksLikePipeRow && !trimmed.contains("||") {
            let parts = splitPipeTokens(trimmed)
            guard parts.count >= 2 else { return nil }
            let slotWidth = max(0.001, max(0, block.width) / Double(parts.count))
            return parts.enumerated().map { idx, part in
                TableCell(
                    text: part,
                    x: block.x + Double(idx) * slotWidth,
                    width: slotWidth,
                    explicitCol: idx
                )
            }
        }

        return nil
    }

    private static func splitPipeTokens(_ trimmed: String) -> [String] {
        var raw = trimmed.split(separator: "|", omittingEmptySubsequences: false).map {
            String($0).trimmingCharacters(in: .whitespaces)
        }
        if trimmed.hasPrefix("|"), !raw.isEmpty {
            raw.removeFirst()
        }
        if trimmed.hasSuffix("|"), !raw.isEmpty {
            raw.removeLast()
        }
        return raw
    }

    private static func isMarkdownSeparatorLine(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let parts = splitPipeTokens(trimmed)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            guard part.contains("-") else { return false }
            return part.unicodeScalars.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
        }
    }

    private static func splitMultiSpaceCells(_ block: StructuredOCRBlock) -> [TableCell]? {
        let trimmed = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard containsRunOfSpaces(trimmed, minSpaces: 2) else { return nil }

        let chars = Array(block.text)
        let totalCount = max(1, chars.count)
        let blockWidth = max(0.001, block.width)

        var cells: [TableCell] = []
        var idx = 0
        while idx < chars.count {
            while idx < chars.count && chars[idx].isWhitespace {
                idx += 1
            }
            guard idx < chars.count else { break }

            let segStart = idx
            var segEnd = idx
            while idx < chars.count {
                if chars[idx] == " " {
                    var spaceEnd = idx
                    while spaceEnd < chars.count && chars[spaceEnd] == " " {
                        spaceEnd += 1
                    }
                    if spaceEnd - idx >= 2 {
                        break
                    }
                    idx = spaceEnd
                } else {
                    segEnd = idx + 1
                    idx += 1
                }
            }

            if segEnd > segStart {
                let segText = String(chars[segStart..<segEnd]).trimmingCharacters(in: .whitespaces)
                if !segText.isEmpty {
                    let segX = block.x + blockWidth * (Double(segStart) / Double(totalCount))
                    let segWidth = max(0.001, blockWidth * (Double(segEnd - segStart) / Double(totalCount)))
                    cells.append(TableCell(text: segText, x: segX, width: segWidth, explicitCol: nil))
                }
            }
        }

        return cells.count >= 2 ? cells : nil
    }

    private static func alignRowsByCanonicalAnchors(
        _ rows: [[TableCell]],
        typicalHeight: Double
    ) -> [[String]] {
        let tolerance = max(0.025, typicalHeight * 0.9)
        var anchors: [ColumnAnchor] = []
        var nextAnchorID = 0
        var assignments: [[(anchorID: Int, text: String)]] = Array(repeating: [], count: rows.count)

        let processingOrder = rows.indices.stableSorted { lhs, rhs in
            if rows[lhs].count != rows[rhs].count {
                return rows[lhs].count > rows[rhs].count
            }
            return lhs < rhs
        }

        for rowIndex in processingOrder {
            let sortedCells = rows[rowIndex].stableSorted { $0.minX < $1.minX }
            var minAllowedAnchorPos = 0

            for cell in sortedCells {
                var bestPos: Int?
                var bestHasOverlap = false
                var bestOverlap = 0.0
                var bestDistance = Double.greatestFiniteMagnitude

                for pos in minAllowedAnchorPos..<anchors.count {
                    let anchor = anchors[pos]
                    guard !anchor.rowIndices.contains(rowIndex) else { continue }

                    let overlap = min(cell.maxX, anchor.bandMaxX) - max(cell.minX, anchor.bandMinX)
                    let leftDiff = abs(cell.minX - anchor.avgMinX)
                    let midDiff = abs(cell.midX - anchor.avgMidX)
                    let rightDiff = abs(cell.maxX - anchor.avgMaxX)
                    let minEdgeDist = min(leftDiff, min(midDiff, rightDiff))

                    let matches = overlap > 0 || minEdgeDist <= tolerance
                    guard matches else { continue }

                    let hasOverlap = overlap > 0
                    if bestPos == nil {
                        bestPos = pos
                        bestHasOverlap = hasOverlap
                        bestOverlap = overlap
                        bestDistance = minEdgeDist
                    } else if hasOverlap && !bestHasOverlap {
                        bestPos = pos
                        bestHasOverlap = true
                        bestOverlap = overlap
                        bestDistance = minEdgeDist
                    } else if hasOverlap && bestHasOverlap {
                        if overlap > bestOverlap || (overlap == bestOverlap && minEdgeDist < bestDistance) {
                            bestPos = pos
                            bestOverlap = overlap
                            bestDistance = minEdgeDist
                        }
                    } else if !hasOverlap && !bestHasOverlap && minEdgeDist < bestDistance {
                        bestPos = pos
                        bestDistance = minEdgeDist
                    }
                }

                if let matchedPos = bestPos {
                    anchors[matchedPos].add(cell, rowIndex: rowIndex)
                    assignments[rowIndex].append((anchors[matchedPos].id, cell.text))
                    minAllowedAnchorPos = matchedPos + 1
                } else {
                    let newAnchor = ColumnAnchor(
                        id: nextAnchorID,
                        avgMinX: cell.minX,
                        avgMidX: cell.midX,
                        avgMaxX: cell.maxX,
                        bandMinX: cell.minX,
                        bandMaxX: cell.maxX,
                        count: 1,
                        rowIndices: [rowIndex]
                    )
                    nextAnchorID += 1
                    anchors.append(newAnchor)
                    anchors = anchors.stableSorted { lhs, rhs in
                        lhs.avgMidX != rhs.avgMidX ? lhs.avgMidX < rhs.avgMidX : lhs.avgMinX < rhs.avgMinX
                    }
                    let insertedPos = anchors.firstIndex { $0.id == newAnchor.id } ?? (anchors.count - 1)
                    assignments[rowIndex].append((newAnchor.id, cell.text))
                    minAllowedAnchorPos = insertedPos + 1
                }
            }
        }

        let orderedAnchors = anchors.stableSorted { lhs, rhs in
            lhs.avgMidX != rhs.avgMidX ? lhs.avgMidX < rhs.avgMidX : lhs.avgMinX < rhs.avgMinX
        }
        var idToColumnIndex: [Int: Int] = [:]
        for (colIdx, anchor) in orderedAnchors.enumerated() {
            idToColumnIndex[anchor.id] = colIdx
        }

        let colCount = orderedAnchors.count
        return assignments.map { rowEntries in
            var rowValues = Array(repeating: "", count: colCount)
            for entry in rowEntries {
                if let colIdx = idToColumnIndex[entry.anchorID] {
                    if rowValues[colIdx].isEmpty {
                        rowValues[colIdx] = entry.text
                    } else {
                        rowValues[colIdx] += " " + entry.text
                    }
                }
            }
            return rowValues
        }
    }

    private static func renderMarkdownTable(_ grid: [[String]], columnCount: Int) -> String {
        var lines: [String] = []
        lines.reserveCapacity(grid.count + 1)

        func formatRow(_ row: [String]) -> String {
            let escaped = row.map { cell in
                cell
                    .replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
                    .replacingOccurrences(of: "|", with: "\\|")
            }
            return "| " + escaped.joined(separator: " | ") + " |"
        }

        lines.append(formatRow(grid[0]))
        let separator = "| " + Array(repeating: "---", count: columnCount).joined(separator: " | ") + " |"
        lines.append(separator)
        for row in grid.dropFirst() {
            lines.append(formatRow(row))
        }
        return lines.joined(separator: "\n")
    }

    private static func renderTsvTable(_ grid: [[String]]) -> String {
        grid.map { row in
            row.map { cell in
                cell
                    .replacingOccurrences(of: "\t", with: " ")
                    .replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    private static func renderCsvTable(_ grid: [[String]]) -> String {
        grid.map { row in
            row.map { cell in
                let needsQuotes = cell.contains(",")
                    || cell.contains("\"")
                    || cell.contains("\n")
                    || cell.contains("\r")
                if !needsQuotes {
                    return cell
                }
                let escaped = cell.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\""
            }.joined(separator: ",")
        }.joined(separator: "\n")
    }

    // MARK: - Code Formatting Helpers

    private static func tryStripDedicatedGutter(_ rows: [[StructuredOCRBlock]]) -> [[StructuredOCRBlock]]? {
        var gutterCandidates: [(rowIndex: Int, gutter: StructuredOCRBlock, codeX: Double)] = []
        for (idx, row) in rows.enumerated() {
            guard row.count >= 2 else { continue }
            let first = row[0]
            let second = row[1]
            guard isStandaloneLineNumberToken(first.text),
                  first.maxX <= second.minX + 0.015
            else {
                continue
            }
            gutterCandidates.append((idx, first, second.minX))
        }

        guard gutterCandidates.count * 2 >= rows.count else {
            return nil
        }

        let gutterMinX = gutterCandidates.map(\.gutter.minX).min() ?? 0
        let gutterMaxX = gutterCandidates.map(\.gutter.maxX).max() ?? 0
        let codeMinX = gutterCandidates.map(\.codeX).min() ?? 1
        guard gutterMaxX <= codeMinX + 0.02, gutterMaxX - gutterMinX <= 0.14 else {
            return nil
        }

        var result: [[StructuredOCRBlock]] = []
        result.reserveCapacity(rows.count)
        for row in rows {
            if let first = row.first,
               isStandaloneLineNumberToken(first.text),
               first.minX >= gutterMinX - 0.02,
               first.maxX <= gutterMaxX + 0.02
            {
                result.append(Array(row.dropFirst()))
            } else {
                result.append(row)
            }
        }
        return result
    }

    private static func tryStripInlineLineNumbers(_ rows: [[StructuredOCRBlock]]) -> ([[StructuredOCRBlock]], Set<Int>)? {
        var matches: [Int: LineNumberMatch] = [:]
        var explicitDelimiterCount = 0

        for (idx, row) in rows.enumerated() {
            guard let first = row.first,
                  let match = parseLeadingLineNumberPrefix(first.text)
            else {
                continue
            }
            matches[idx] = match
            if match.hasExplicitDelimiter {
                explicitDelimiterCount += 1
            }
        }

        guard matches.count * 2 >= rows.count else {
            return nil
        }

        // If prefixes don't use an explicit `|` or `:` delimiter, verify the numbers form a
        // plausible ascending line-number sequence rather than ordinary numeric text.
        if explicitDelimiterCount == 0 {
            let orderedNumbers = rows.indices.compactMap { matches[$0]?.number }
            guard isPlausibleLineNumberSequence(orderedNumbers) else {
                return nil
            }
        }

        var result = rows
        var strippedIndices: Set<Int> = []
        for (idx, match) in matches {
            var row = result[idx]
            let original = row[0]
            if match.remainder.trimmingCharacters(in: .whitespaces).isEmpty && row.count > 1 {
                row.removeFirst()
            } else if match.remainder.trimmingCharacters(in: .whitespaces).isEmpty {
                row = []
            } else {
                row[0] = StructuredOCRBlock(
                    text: match.remainder,
                    x: original.x,
                    y: original.y,
                    width: original.width,
                    height: original.height
                )
                strippedIndices.insert(idx)
            }
            result[idx] = row
        }
        return (result, strippedIndices)
    }

    private static func isStandaloneLineNumberToken(_ text: String) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.hasSuffix("|") || trimmed.hasSuffix("│") || trimmed.hasSuffix(":") {
            trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        guard !trimmed.isEmpty, trimmed.count <= 6 else { return false }
        return trimmed.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.decimalDigits.contains($0) }
    }

    private static func parseLeadingLineNumberPrefix(_ text: String) -> LineNumberMatch? {
        let chars = Array(text)
        var i = 0
        while i < chars.count && chars[i] == " " {
            i += 1
        }
        let digitStart = i
        while i < chars.count && chars[i].isASCII && chars[i].isNumber && (i - digitStart) < 6 {
            i += 1
        }
        guard i > digitStart,
              let number = Int(String(chars[digitStart..<i]))
        else {
            return nil
        }

        var j = i
        while j < chars.count && chars[j] == " " {
            j += 1
        }

        if j < chars.count && (chars[j] == "|" || chars[j] == "│" || chars[j] == ":") {
            let remainder = String(chars[(j + 1)...])
            return LineNumberMatch(number: number, hasExplicitDelimiter: true, remainder: remainder)
        }

        // Plain digits followed by at least one space (and not starting with arithmetic operators)
        if j > i {
            let remainder = String(chars[i...])
            let trimmedRemainder = remainder.trimmingCharacters(in: .whitespaces)
            if let firstChar = trimmedRemainder.first, "+-*/%=<>.,".contains(firstChar) {
                return nil
            }
            return LineNumberMatch(number: number, hasExplicitDelimiter: false, remainder: remainder)
        }

        return nil
    }

    private static func isPlausibleLineNumberSequence(_ numbers: [Int]) -> Bool {
        guard numbers.count >= 2 else { return false }
        var ascendingPairs = 0
        var totalPairs = 0
        for idx in 1..<numbers.count {
            totalPairs += 1
            if numbers[idx] > numbers[idx - 1] && numbers[idx] - numbers[idx - 1] <= 50 {
                ascendingPairs += 1
            }
        }
        return totalPairs > 0 && ascendingPairs * 2 >= totalPairs
    }

    private static func estimateTypicalCharWidth(_ blocks: [StructuredOCRBlock]) -> Double {
        var samples: [Double] = []
        for block in blocks {
            let trimmed = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2, block.width > 0 else { continue }
            samples.append(block.width / Double(trimmed.count))
        }
        if let med = median(samples) {
            return max(0.002, med)
        }
        let heights = blocks.map { max(0, $0.height) }.filter { $0 > 0 }
        if let medHeight = median(heights) {
            return max(0.002, medHeight * 0.55)
        }
        return 0.01
    }

    private static func median(_ values: [Double]) -> Double? {
        let finite = values.filter(\.isFinite)
        guard !finite.isEmpty else { return nil }
        let sorted = finite.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }

    private static func countLeadingSpaces(_ text: String) -> Int {
        var count = 0
        for ch in text {
            if ch == " " {
                count += 1
            } else if ch == "\t" {
                count += 2
            } else {
                break
            }
        }
        return count
    }

    private static func trimTrailingWhitespace(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let prev = text.index(before: end)
            if text[prev].isWhitespace {
                end = prev
            } else {
                break
            }
        }
        return String(text[..<end])
    }

    private static func trimLeadingAndTrailingSpaces(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
