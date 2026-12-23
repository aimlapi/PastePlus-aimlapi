import Foundation

/// 实时文本里的一个文字块：一段连续文字，可能包含多个视觉行。
public struct LiveTextElement {
    public let text: String
    /// 第 n 个视觉行在 `text` 里的 UTF-16 范围；没有这一行时 `location` 为 `NSNotFound`。
    public let rangeOfLine: (Int) -> NSRange
    /// 一段文字的外框：左下角原点，单位与画布相同。
    public let frameOfRange: (NSRange) -> CGRect

    public init(
        text: String,
        rangeOfLine: @escaping (Int) -> NSRange,
        frameOfRange: @escaping (NSRange) -> CGRect
    ) {
        self.text = text
        self.rangeOfLine = rangeOfLine
        self.frameOfRange = frameOfRange
    }
}

/// 画面上的一行字，以及它和上一行之间原来的分隔。
public struct LiveTextLine: Equatable {
    public var block: StructuredOCRBlock
    /// 另起一行时含换行；同一段排不下折到下一行时是空格或空串。
    public var separator: String

    public init(block: StructuredOCRBlock, separator: String) {
        self.block = block
        self.separator = separator
    }
}

/// 把实时文本的文字块拆成逐行文字和位置。
///
/// 实时文本会把自动换行的段落并成一整行，直接取整段外框会盖住好几行；
/// 复制表格、AI 标注和原位翻译都按画面上看到的一行一行处理，所以要按视觉行拆开。
public enum LiveTextLineLayout {
    /// 坐标换算为左上角原点、0...1。
    /// 任何一块文字拿不到完整的行或有效的位置时返回 nil，避免悄悄丢字；由调用方改用其他识别方式。
    public static func blocks(from elements: [LiveTextElement], canvas: CGSize) -> [StructuredOCRBlock]? {
        guard canvas.width > 0, canvas.height > 0 else { return nil }
        let bounds = CGRect(origin: .zero, size: canvas)
        var blocks: [StructuredOCRBlock] = []

        for element in elements {
            let text = element.text as NSString
            var end = 0
            // 行数不会超过字符数，以此为上限，接口返回异常值时也不会死循环。
            for line in 0..<text.length {
                let range = element.rangeOfLine(line)
                guard range.location != NSNotFound else { break }
                guard range.length > 0 else { continue }
                guard range.location >= end, range.length <= text.length - range.location,
                      isBlank(text, from: end, to: range.location) else { return nil }
                end = range.location + range.length

                let frame = element.frameOfRange(range)
                guard frame.minX.isFinite, frame.minY.isFinite,
                      frame.width.isFinite, frame.height.isFinite,
                      frame.width > 0, frame.height > 0,
                      frame.intersects(bounds) else { return nil }
                blocks.append(StructuredOCRBlock(
                    text: text.substring(with: range),
                    x: Double(frame.minX / canvas.width),
                    y: Double(1 - frame.maxY / canvas.height),
                    width: Double(frame.width / canvas.width),
                    height: Double(frame.height / canvas.height)
                ))
            }
            guard isBlank(text, from: end, to: text.length) else { return nil }
        }
        return blocks
    }

    /// 对照系统给的全文，标出每一行和上一行之间的分隔。对不上时一律当作另起一行，不丢字。
    public static func lines(_ blocks: [StructuredOCRBlock], in transcript: String) -> [LiveTextLine] {
        var rest = transcript[...]
        return blocks.enumerated().map { index, block in
            let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let separator = rest.prefix(while: \.isWhitespace)
            guard rest.dropFirst(separator.count).hasPrefix(text) else {
                return LiveTextLine(block: block, separator: "\n")
            }
            rest = rest.dropFirst(separator.count + text.count)
            // 第一行前面原来是什么，从这一块里看不出来，也按另起一行算。
            return LiveTextLine(block: block, separator: index == 0 ? "\n" : String(separator))
        }
    }

    public static func transcript(of lines: [LiveTextLine]) -> String {
        lines.map { $0.separator + $0.block.text }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 到这个高度为止整张识别最快也最准，笔记本和 4K 屏的整屏截图都在内；再高就会漏字，甚至整张判成没有文字，
    /// 边长到 8192 还会直接报错。
    private static let maximumWholeHeight = 2400
    /// 高图切成的横条最高这么高。
    private static let maximumTileHeight = 1800
    /// 宽度到了系统上限才切，免得切断一行字。
    private static let maximumWidth = 8000
    /// 相邻横条的重叠，要比一行字高，压在切口上的行才总有一条能看全。
    private static let overlap = 200

    /// 一张图要分几块识别（像素，左上角原点）；不算太高的图就是整张一块。
    public static func tiles(width: Int, height: Int) -> [CGRect] {
        let columns = (max(1, width) - 1) / maximumWidth + 1
        let count = height > maximumWholeHeight ? (height - overlap - 1) / (maximumTileHeight - overlap) + 1 : 1
        return (0..<columns).flatMap { column in
            let left = width * column / columns
            let right = width * (column + 1) / columns
            return strips(of: CGRect(x: left, y: 0, width: right - left, height: height), count: count)
        }
    }

    /// 大图上字少、留白多时，系统粗看一眼就当成没有文字；对半切开再认就认得出来。已经够小时返回 nil。
    public static func halves(of tile: CGRect) -> [CGRect]? {
        guard max(tile.width, tile.height) > 2048, tile.height > 800 else { return nil }
        return strips(of: tile, count: 2)
    }

    /// 高度尽量均匀：又宽又扁的一条，系统容易认漏。
    private static func strips(of frame: CGRect, count: Int) -> [CGRect] {
        guard count > 1 else { return [frame] }
        let step = ((frame.height - CGFloat(overlap)) / CGFloat(count)).rounded(.up)
        return (0..<count).map { index in
            let top = frame.minY + CGFloat(index) * step
            return CGRect(
                x: frame.minX,
                y: top,
                width: frame.width,
                height: min(step + CGFloat(overlap), frame.maxY - top)
            )
        }
    }

    /// 把各块的行拼回整图坐标。贴着切口的行可能只剩半截，由相邻那块提供；两块都看全的行只留一份。
    public static func merge(
        _ tiles: [(frame: CGRect, lines: [LiveTextLine])],
        canvas: CGSize
    ) -> [LiveTextLine] {
        // 小于重叠的一半，两块各自量出的位置差几个像素时，边界上的行也不会两头都不要。
        let cutMargin = Double(overlap) * 0.4
        let blankGap = Double(overlap) / canvas.height
        // 一组读完再读下一组；`index` 连着的两行，系统本来就是挨着读的。
        var columns: [[(index: Int, line: LiveTextLine)]] = []
        var index = 0
        for (frame, lines) in tiles {
            var parts: [[(index: Int, line: LiveTextLine)]] = []
            index += 1
            for line in lines {
                index += 1
                let block = StructuredOCRBlock(
                    text: line.block.text,
                    x: (frame.minX + line.block.x * frame.width) / canvas.width,
                    y: (frame.minY + line.block.y * frame.height) / canvas.height,
                    width: line.block.width * frame.width / canvas.width,
                    height: line.block.height * frame.height / canvas.height
                )
                let middle = (block.y + block.height / 2) * canvas.height
                guard frame.minY <= 0 || middle > frame.minY + cutMargin,
                      frame.maxY >= canvas.height || middle < frame.maxY - cutMargin,
                      !columns.joined().contains(where: { isSameLine($0.line.block, block) }) else { continue }
                let placed = (index, LiveTextLine(block: block, separator: line.separator))
                // 往回跳到更高的位置，就是开始读下一栏。
                if let last = parts.last?.last?.line.block, block.y + block.height / 2 > last.y {
                    parts[parts.count - 1].append(placed)
                } else {
                    parts.append([placed])
                }
            }
            // 切口上还没读完的几栏，和这一块里的各栏一一对得上时，各自接着往下排，早已读完的侧栏就不会插进正文；
            // 对不上时照系统的顺序接在最后，聊天记录才不会被拆成左右两边。
            let starts = parts.map { $0[0].line.block }
            let reach = (starts.map(\.y).min() ?? 0) - blankGap
            let ends = columns.map { $0[$0.count - 1].line.block }
            let open = ends.indices.filter { ends[$0].y + ends[$0].height > reach }
            let next = starts.compactMap { start in open.last { sharesColumn(ends[$0], start) } }
            if parts.count == open.count, Set(next) == Set(open) {
                for (column, part) in zip(next, parts) { columns[column] += part }
            } else {
                columns += parts
            }
        }

        // 横贯整张图的大片空白（多半是翻页）把内容分成上下几部分，上面的全读完再读下面的，双栏论文才会一页一页读。
        let lines = columns.flatMap { $0 }
        var sections: [Set<Int>] = [[]]
        var bottom = 0.0
        for item in lines.stableSorted(by: { $0.line.block.y < $1.line.block.y }) {
            if item.line.block.y - bottom > blankGap { sections.append([]) }
            sections[sections.count - 1].insert(item.index)
            bottom = max(bottom, item.line.block.y + item.line.block.height)
        }
        let merged = sections.flatMap { section in lines.filter { section.contains($0.index) } }
        return merged.enumerated().map { position, item in
            var line = item.line
            // 前一行不是原来那行时，确实就在正上方才接成一段，免得把两栏文字粘在一起。
            if position > 0, merged[position - 1].index + 1 != item.index,
               !isAbove(merged[position - 1].line.block, line.block, within: line.block.height * 1.5) {
                line.separator = "\n"
            }
            return line
        }
    }

    private static func isSameLine(_ a: StructuredOCRBlock, _ b: StructuredOCRBlock) -> Bool {
        abs((a.y + a.height / 2) - (b.y + b.height / 2)) < min(a.height, b.height) / 2 && sharesColumn(a, b)
    }

    private static func isAbove(_ a: StructuredOCRBlock, _ b: StructuredOCRBlock, within distance: Double) -> Bool {
        a.y < b.y && b.y - (a.y + a.height) < distance && sharesColumn(a, b)
    }

    private static func sharesColumn(_ a: StructuredOCRBlock, _ b: StructuredOCRBlock) -> Bool {
        a.x < b.x + b.width && b.x < a.x + a.width
    }

    private static func isBlank(_ text: NSString, from start: Int, to end: Int) -> Bool {
        text.substring(with: NSRange(location: start, length: end - start))
            .allSatisfy(\.isWhitespace)
    }
}
