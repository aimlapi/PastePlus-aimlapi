import Darwin
import Foundation

/// 判断一个地址属于哪种网络。只接受来自私有网段和组网工具网段的连接。
public enum SyncNetworkKind: String, Sendable, Equatable {
    case loopback
    case lan
    /// Tailscale 及同类工具使用的网段。
    case overlay
    case linkLocal
    /// 代理软件的虚拟地址，拨过去不通。
    case excluded
    case `public`
}

public struct SyncEndpoint: Codable, Hashable, Sendable {
    public var host: String
    public var port: UInt16

    public init(host: String, port: UInt16 = SyncProtocol.defaultPort) {
        self.host = host
        self.port = port
    }

    /// 接受 `100.64.0.3`、`my-mac.tail1234.ts.net`、`192.168.1.5:47823`、`[fd7a::1]:47823`。
    public init?(userInput: String) {
        var text = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 253 + 8 else { return nil }
        var port = SyncProtocol.defaultPort
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            let tail = text[text.index(after: close)...]
            if !tail.isEmpty {
                guard tail.hasPrefix(":"), let value = UInt16(tail.dropFirst()), value > 0 else { return nil }
                port = value
            }
            text = String(text[text.index(after: text.startIndex)..<close])
            guard SyncAddress.bytes(of: text)?.count == 16 else { return nil }
        } else if text.filter({ $0 == ":" }).count == 1 {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            guard let value = UInt16(parts[1]), value > 0 else { return nil }
            port = value
            text = String(parts[0])
        }
        if SyncAddress.bytes(of: text) == nil {
            // 不是 IP 就当作域名，只允许域名里会出现的字符。
            let labels = text.split(separator: ".", omittingEmptySubsequences: false)
            let isAllDigits = labels.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }
            guard !isAllDigits, labels.allSatisfy({ label in
                !label.isEmpty && label.utf8.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
            }) else { return nil }
        }
        self.init(host: text, port: port)
    }
}

package enum SyncAddress {
    /// IPv4 返回 4 字节，IPv6 返回 16 字节；映射成 IPv6 的 IPv4 地址按 IPv4 处理。
    package static func bytes(of host: String) -> [UInt8]? {
        let text = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 { return withUnsafeBytes(of: v4) { Array($0) } }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, text, &v6) == 1 else { return nil }
        let bytes = withUnsafeBytes(of: v6) { Array($0) }
        if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF { return Array(bytes[12...]) }
        return bytes
    }

    package static func kind(of host: String) -> SyncNetworkKind {
        guard let bytes = bytes(of: host) else { return .public }
        if bytes.count == 4 {
            switch (bytes[0], bytes[1]) {
            case (127, _): return .loopback
            case (10, _), (192, 168): return .lan
            case (172, 16...31): return .lan
            case (100, 64...127): return .overlay
            case (169, 254): return .linkLocal
            case (198, 18...19): return .excluded
            default: return .public
            }
        }
        if bytes[0..<15].allSatisfy({ $0 == 0 }), bytes[15] == 1 { return .loopback }
        if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 { return .linkLocal }
        if bytes.starts(with: [0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0]) { return .overlay }
        return bytes[0] & 0xFE == 0xFC ? .lan : .public
    }

    package struct Interface: Equatable, Sendable {
        package let host: String
        package let mask: [UInt8]

        package init(host: String, mask: [UInt8]) {
            self.host = host
            self.mask = mask
        }

        /// 对方和这块网卡在同一个网段里。
        func contains(_ other: [UInt8]) -> Bool {
            guard let mine = SyncAddress.bytes(of: host), mine.count == other.count, mask.count == other.count,
                  mask.contains(where: { $0 != 0 })
            else { return false }
            return zip(zip(mine, other), mask).allSatisfy { ($0.0 & $1) == ($0.1 & $1) }
        }
    }

    /// 和这个地址的连接走的是哪种网络。拿不准就说拿不准，不能让用户去猜。
    package static func route(to host: String, interfaces: @autoclosure () -> [Interface] = localInterfaces()) -> SyncDeviceStatus.Connection {
        switch kind(of: host) {
        case .linkLocal: return .lan
        case .overlay:
            // 100.64.0.0/10 也可能是别的组网工具在用。本机有 Tailscale 专用的 IPv6 地址，才能确定是它。
            return interfaces().contains { kind(of: $0.host) == .overlay && bytes(of: $0.host)?.count == 16 } ? .tailscale : .other
        case .lan, .public:
            guard let bytes = bytes(of: host) else { return .other }
            return interfaces().contains { $0.contains(bytes) } ? .lan : .other
        case .loopback, .excluded: return .other
        }
    }

    /// 只有这些来源的连接才会被理会：私有网段、组网工具，以及和本机在同一网段的地址。
    ///
    /// 最后一条是为了公网 IPv6：家里的电脑大多有公网 IPv6 地址，自动发现常会选中它，两台电脑其实仍在同一个局域网。
    package static func acceptsInbound(
        from host: String, interfaces: @autoclosure () -> [Interface] = localInterfaces(), allowsLoopback: Bool = false
    ) -> Bool {
        switch kind(of: host) {
        case .lan, .overlay, .linkLocal: return true
        case .loopback: return allowsLoopback
        case .excluded: return false
        case .public:
            guard let bytes = bytes(of: host) else { return false }
            return interfaces().contains { $0.contains(bytes) }
        }
    }

    /// 本机可以告诉对方的地址。链路本地地址离开这台电脑就没有意义，公网地址对方拨进来也会被拒绝，都不包含。
    package static func localAddresses() -> [String] {
        sorted(localInterfaces().map(\.host).filter { [.lan, .overlay].contains(kind(of: $0)) })
    }

    package static func localInterfaces() -> [Interface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [Interface] = []
        var cursor = list
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = entry.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let host = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            guard !out.contains(where: { $0.host == host }) else { continue }
            out.append(Interface(host: host, mask: maskBytes(entry.pointee.ifa_netmask, family: family)))
        }
        return out
    }

    private static func maskBytes(_ mask: UnsafeMutablePointer<sockaddr>?, family: Int32) -> [UInt8] {
        guard let mask else { return [] }
        if family == AF_INET {
            return mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) }
            }
        }
        return mask.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
            withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) }
        }
    }

    /// 局域网在前，组网工具在后；IPv4 在前。
    package static func sorted(_ hosts: [String]) -> [String] {
        func order(_ host: String) -> Int {
            (kind(of: host) == .overlay ? 2 : 0) + ((bytes(of: host)?.count ?? 16) == 4 ? 0 : 1)
        }
        return hosts.enumerated()
            .sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }
            .map(\.element)
    }
}
