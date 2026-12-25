extension Sequence {
    /// 与 `sorted(by:)` 结果一致的排序，全工程共用一份算法代码。
    ///
    /// 标准库会为每种元素、每个比较闭包各编译一整份 Timsort（约 3 KB），几十处加起来超过 100 KB。
    /// 这里改为对下标排序，算法只编译一份；比较次序和相等元素的先后都与标准库相同。
    /// 逐帧、逐像素或跟随鼠标移动的热点代码继续直接用 `sorted(by:)`。
    @inlinable
    public func stableSorted(by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        let items = Array(self)
        return IndexSort.order(count: items.count) { areInIncreasingOrder(items[$0], items[$1]) }
            .map { items[$0] }
    }
}

@usableFromInline
enum IndexSort {
    /// `dynamic` 阻止编译器为每个调用处的闭包再克隆一份排序算法。
    @usableFromInline
    dynamic static func order(count: Int, by areInIncreasingOrder: (Int, Int) -> Bool) -> [Int] {
        (0..<count).sorted(by: areInIncreasingOrder)
    }
}
