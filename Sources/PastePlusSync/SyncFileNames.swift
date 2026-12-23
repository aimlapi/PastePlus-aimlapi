import Foundation

/// 设备的系统。以后会有新的平台，这个版本不认识也不能拒收整条消息，转告别人时还要原样保留。
public struct SyncPlatform: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let mac = SyncPlatform(rawValue: "mac")
    public static let windows = SyncPlatform(rawValue: "win")
}

/// 把对方发来的相对路径变成能在本机安全创建的相对路径。
///
/// 对方也是自己的设备，但文件名仍然当作不可信输入处理：拒绝越界路径，替换系统不允许的字符，
/// 处理保留名、过长的名字，以及大小写不同但在本机会互相覆盖的重名。
package struct SyncFileNameResolver {
    private let platform: SyncPlatform
    /// 原路径 → 本机路径。同一个文件夹下的内容要落到同一个本机文件夹里。
    /// 按字节区分：Swift 认为「é」的两种编码相等，但在 Windows 上它们可以是两个不同的文件。
    private var resolved: [Data: String] = [:]
    /// 每个本机文件夹里已经占用的名字。
    private var taken: [String: Set<String>] = [:]

    package init(platform: SyncPlatform) {
        self.platform = platform
    }

    /// 返回 nil 表示路径越界或无法使用，应整份拒收。
    package mutating func resolve(_ path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !components.isEmpty, components.count <= 64 else { return nil }
        var original = ""
        var local = ""
        for component in components {
            guard !component.isEmpty, component != ".", component != ".." else { return nil }
            original = original.isEmpty ? component : original + "/" + component
            if let known = resolved[Data(original.utf8)] {
                local = known
                continue
            }
            let name = unique(Self.safeName(component, platform: platform), in: local)
            local = local.isEmpty ? name : local + "/" + name
            resolved[Data(original.utf8)] = local
        }
        return local
    }

    private mutating func unique(_ name: String, in parent: String) -> String {
        var candidate = name
        var number = 2
        while !taken[parent, default: []].insert(candidate.precomposedStringWithCanonicalMapping.lowercased()).inserted {
            let (stem, suffix) = Self.splitExtension(name)
            candidate = "\(stem) (\(number))\(suffix)"
            number += 1
        }
        return candidate
    }

    package static func safeName(_ name: String, platform: SyncPlatform) -> String {
        var out = String.UnicodeScalarView()
        for scalar in name.precomposedStringWithCanonicalMapping.unicodeScalars {
            let forbidden = scalar.value < 0x20 || scalar.value == 0x7F || scalar == "/"
                || (platform == .windows && "<>:\"\\|?*".unicodeScalars.contains(scalar))
            out.append(forbidden ? "_" : scalar)
        }
        var safe = String(out)
        if platform == .windows {
            while let last = safe.last, last == "." || last == " " { safe.removeLast() }
            let stem = safe.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map {
                String($0).trimmingCharacters(in: CharacterSet(charactersIn: " ")).uppercased()
            } ?? ""
            let reserved: Set<String> = ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]
            let numbered = stem.unicodeScalars.count == 4 && (stem.hasPrefix("COM") || stem.hasPrefix("LPT"))
                && "123456789¹²³".unicodeScalars.contains(stem.unicodeScalars.last!)
            if reserved.contains(stem) || numbered { safe = "_" + safe }
        }
        if safe.isEmpty || safe == "." || safe == ".." { safe = "_" }
        return shorten(safe)
    }

    /// 名字最长 240 字节（留出「 (2)」的位置），保留扩展名。
    private static func shorten(_ name: String) -> String {
        let limit = 240
        guard name.utf8.count > limit else { return name }
        var (stem, suffix) = splitExtension(name)
        if suffix.utf8.count > 32 { (stem, suffix) = (name, "") }
        while stem.utf8.count + suffix.utf8.count > limit, !stem.isEmpty { stem.unicodeScalars.removeLast() }
        return stem + suffix
    }

    private static func splitExtension(_ name: String) -> (stem: String, suffix: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        return (String(name[..<dot]), String(name[dot...]))
    }

    /// 符号链接只接受始终留在同一个顶层文件夹里的相对路径。
    ///
    /// 几条链接可以串起来绕到外面（`a → ..`，`b → a/..`），所以要像系统那样逐级展开，不能只看字面。
    /// - Parameter links: 整份清单里的链接，路径 → 目标。
    package static func linksStayInside(_ links: [String: String]) -> Bool {
        links.allSatisfy { path, target in
            var place = path.split(separator: "/").map(String.init)
            guard place.count >= 2 else { return false }
            let top = place[0]
            place.removeLast()
            var pending = Array(target.split(separator: "/").map(String.init).reversed())
            guard isPlainLink(target) else { return false }
            var hops = 0
            while let component = pending.popLast() {
                if component == "." { continue }
                if component == ".." { place.removeLast() } else { place.append(component) }
                guard place.first == top else { return false }
                if let next = links[place.joined(separator: "/")] {
                    hops += 1
                    guard hops <= 32, isPlainLink(next) else { return false }
                    place.removeLast()
                    pending.append(contentsOf: next.split(separator: "/").map(String.init).reversed())
                }
            }
            return true
        }
    }

    private static func isPlainLink(_ target: String) -> Bool {
        !target.isEmpty && !target.hasPrefix("/") && !target.contains("\0") && target.utf8.count <= 1024
    }
}
