import SwiftUI

/// 大块界面片段的边界，写法固定为：
///
///     private dynamic var header: ViewPart<some View> { ViewPart {
///         …
///     } }
///
/// `some View` 成员的真实类型会完整嵌进父级的每一层修饰类型里，片段越大、层数越多，重复越多，
/// 全工程合计约 600 KB。加上 `dynamic` 后，父级类型里只留一个引用，运行时的界面结构和行为不变。
///
/// - 两部分缺一不可：没有 `dynamic` 不起作用；直接写 `dynamic … -> some View`，
///   编译器会给返回值套一层 `AnyView`，所以要用不参与布局的 `Group` 包住。
/// - 只用在大片段上。几行的小片段照常写 `some View`，加边界反而多一次类型查找。
typealias ViewPart<Content> = Group<Content>
