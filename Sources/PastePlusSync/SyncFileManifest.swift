import Darwin
import Foundation

/// 要发送的文件：清单，以及按清单顺序首尾相接的内容流。
package struct SyncFileManifest: Sendable {
    package let items: [SyncFileItem]
    /// 与 `items` 一一对应的本机位置。
    let locations: [URL]
    package let totalSize: Int64

    /// 列出文件和文件夹里的全部内容。读不到的单个文件直接报错：宁可不同步，也不能悄悄少一个文件。
    package init(urls: [URL], limit: Int = SyncProtocol.maximumFileItems) throws {
        var items: [SyncFileItem] = []
        var locations: [URL] = []
        var names = Set<String>()
        for url in urls {
            // 从不同文件夹里选中的同名文件，放到一起时要改名。
            var name = url.lastPathComponent.precomposedStringWithCanonicalMapping
            guard !name.isEmpty, name != "/" else { throw SyncError.sourceUnavailable }
            var number = 2
            while !names.insert(name.lowercased()).inserted {
                let base = url.deletingPathExtension().lastPathComponent
                let suffix = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
                name = "\(base) (\(number))\(suffix)".precomposedStringWithCanonicalMapping
                number += 1
            }
            try Self.collect(url, as: name, into: &items, &locations, limit: limit)
        }
        let links = Dictionary(items.compactMap { item in item.link.map { (item.path, $0) } }, uniquingKeysWith: { $1 })
        if !links.isEmpty, !SyncFileNameResolver.linksStayInside(links) {
            // 指向文件夹外面的链接，在另一台电脑上没有意义，去掉它们。
            let safe = items.indices.filter { index in
                guard let link = items[index].link else { return true }
                return SyncFileNameResolver.linksStayInside([items[index].path: link])
            }
            let kept = Dictionary(safe.compactMap { index in items[index].link.map { (items[index].path, $0) } }, uniquingKeysWith: { $1 })
            let final = SyncFileNameResolver.linksStayInside(kept) ? safe : safe.filter { items[$0].link == nil }
            (items, locations) = (final.map { items[$0] }, final.map { locations[$0] })
        }
        self.items = items
        self.locations = locations
        totalSize = items.reduce(0) { $0 + $1.streamSize }
    }

    private static func collect(
        _ url: URL, as path: String, into items: inout [SyncFileItem], _ locations: inout [URL], limit: Int
    ) throws {
        guard items.count < limit else { throw SyncError.tooLarge }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw SyncError.sourceUnavailable }
        let modified = Int64(info.st_mtimespec.tv_sec) * 1000 + Int64(info.st_mtimespec.tv_nsec) / 1_000_000
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            items.append(SyncFileItem(path: path, modifiedMillis: modified, isDirectory: true))
            locations.append(url)
            let children = try contents(of: url)
            for child in children {
                try collect(
                    url.appendingPathComponent(child), as: path + "/" + child.precomposedStringWithCanonicalMapping,
                    into: &items, &locations, limit: limit
                )
            }
        case S_IFREG:
            guard access(url.path, R_OK) == 0 else { throw SyncError.sourceUnavailable }
            items.append(SyncFileItem(
                path: path, size: Int64(info.st_size), modifiedMillis: modified,
                isExecutable: info.st_mode & S_IXUSR != 0,
                isQuarantined: getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) > 0
            ))
            locations.append(url)
        case S_IFLNK:
            // 直接选中的链接按它指向的内容发送；文件夹里面的保留为链接。
            if !path.contains("/") {
                let target = url.resolvingSymlinksInPath()
                guard target.path != url.path else { throw SyncError.sourceUnavailable }
                try collect(target, as: path, into: &items, &locations, limit: limit)
            } else if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
                items.append(SyncFileItem(path: path, link: target))
                locations.append(url)
            }
        default:
            // 套接字、管道、设备文件没有可以复制的内容。
            break
        }
    }

    private static func contents(of url: URL) throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0 != ".DS_Store" }.sorted()
        } catch {
            throw SyncError.sourceUnavailable
        }
    }

    /// 读取内容流里的一段。文件在发送途中被改动或删除时报错，不发送新旧混杂的内容。
    package func read(_ range: Range<Int64>) throws -> Data {
        var out = Data(capacity: range.count)
        var start: Int64 = 0
        for (index, item) in items.enumerated() where item.streamSize > 0 {
            let end = start + item.streamSize
            defer { start = end }
            let lower = max(range.lowerBound, start)
            let upper = min(range.upperBound, end)
            guard lower < upper else { continue }
            out.append(try Self.read(locations[index], item, offset: lower - start, count: Int(upper - lower)))
        }
        guard out.count == range.count else { throw SyncError.sourceUnavailable }
        return out
    }

    private static func read(_ url: URL, _ item: SyncFileItem, offset: Int64, count: Int) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw SyncError.sourceUnavailable }
        defer { close(descriptor) }
        func isUnchanged() -> Bool {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { return false }
            let modified = Int64(info.st_mtimespec.tv_sec) * 1000 + Int64(info.st_mtimespec.tv_nsec) / 1_000_000
            return Int64(info.st_size) == item.size && modified == item.modifiedMillis
        }
        guard isUnchanged() else { throw SyncError.sourceUnavailable }
        var data = Data(count: count)
        let complete = data.withUnsafeMutableBytes { buffer in
            var done = 0
            while done < count {
                let got = pread(descriptor, buffer.baseAddress! + done, count - done, offset + Int64(done))
                if got < 0, errno == EINTR { continue }
                guard got > 0 else { return false }
                done += got
            }
            return true
        }
        guard complete, isUnchanged() else { throw SyncError.sourceUnavailable }
        return data
    }
}

/// 把收到的内容流还原成文件。先写进临时文件夹，全部完成后才移动到最终位置，不会留下残缺的文件。
package final class SyncFileReceiver {
    private struct Target {
        let item: SyncFileItem
        let url: URL
    }

    private let workspace: URL
    private let destination: URL
    private var targets: [Target] = []
    private var links: [(url: URL, target: String)] = []
    private var current = 0
    private var handle: Int32 = -1
    private var writtenInCurrent: Int64 = 0
    private var topLevel: [URL] = []

    /// - Parameters:
    ///   - workspace: 临时文件夹，与 `destination` 在同一个磁盘上。
    ///   - destination: 完成后的文件夹，此时还不存在。
    package init(items: [SyncFileItem], workspace: URL, destination: URL) throws {
        self.workspace = workspace
        self.destination = destination
        guard !items.isEmpty, items.count <= SyncProtocol.maximumFileItems,
              items.allSatisfy({ $0.size >= 0 }), Set(items.map { Data($0.path.utf8) }).count == items.count
        else { throw SyncError.malformed }
        let declaredLinks = Dictionary(items.compactMap { item in item.link.map { (item.path, $0) } }, uniquingKeysWith: { $1 })
        guard SyncFileNameResolver.linksStayInside(declaredLinks) else { throw SyncError.malformed }

        let manager = FileManager.default
        try? manager.removeItem(at: workspace)
        try manager.createDirectory(at: workspace, withIntermediateDirectories: true)
        var resolver = SyncFileNameResolver(platform: .mac)
        for item in items {
            guard let path = resolver.resolve(item.path) else { throw SyncError.malformed }
            let url = workspace.appendingPathComponent(path)
            if !path.contains("/") { topLevel.append(destination.appendingPathComponent(path)) }
            if let link = item.link {
                links.append((url, link))
            } else {
                targets.append(Target(item: item, url: url))
            }
        }
        guard !topLevel.isEmpty else { throw SyncError.malformed }
    }

    deinit {
        if handle >= 0 { close(handle) }
    }

    /// 按顺序写入下一段。
    package func write(_ data: Data) throws {
        var remaining = data[...]
        while true {
            try openNextIfNeeded()
            guard current < targets.count else {
                guard remaining.isEmpty else { throw SyncError.malformed }
                return
            }
            guard !remaining.isEmpty else { return }
            let room = targets[current].item.streamSize - writtenInCurrent
            let part = remaining.prefix(Int(min(Int64(remaining.count), room)))
            try writeAll(part)
            writtenInCurrent += Int64(part.count)
            remaining = remaining.dropFirst(part.count)
        }
    }

    private func writeAll(_ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            var done = 0
            while done < buffer.count {
                let written = Darwin.write(handle, buffer.baseAddress! + done, buffer.count - done)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw errno == ENOSPC || errno == EDQUOT ? SyncError.diskFull : SyncError.sourceUnavailable }
                done += written
            }
        }
    }

    /// 关闭写完的文件，创建文件夹和空文件，停在下一个需要内容的文件上。
    private func openNextIfNeeded() throws {
        while current < targets.count {
            let target = targets[current]
            if handle >= 0 {
                guard writtenInCurrent == target.item.streamSize else { return }
                close(handle)
                handle = -1
                applyAttributes(target)
                current += 1
                continue
            }
            let manager = FileManager.default
            if target.item.isDirectory {
                try manager.createDirectory(at: target.url, withIntermediateDirectories: true)
                current += 1
                continue
            }
            try manager.createDirectory(at: target.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // O_EXCL | O_NOFOLLOW：绝不覆盖已有文件，也不顺着链接写到别处。
            handle = open(target.url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, target.item.isExecutable ? 0o755 : 0o644)
            guard handle >= 0 else { throw errno == ENOSPC || errno == EDQUOT ? SyncError.diskFull : SyncError.sourceUnavailable }
            writtenInCurrent = 0
        }
    }

    private func applyAttributes(_ target: Target) {
        setModified(target.url, target.item.modifiedMillis)
        if target.item.isQuarantined {
            // 0081：来自其他应用、尚未确认。打开时系统会照常询问。
            let value = String(format: "0081;%08x;PastePlus;", Int(Date().timeIntervalSince1970))
            _ = value.withCString { setxattr(target.url.path, "com.apple.quarantine", $0, strlen($0), 0, XATTR_NOFOLLOW) }
        }
    }

    private func setModified(_ url: URL, _ millis: Int64) {
        guard millis > 0 else { return }
        let time = timespec(tv_sec: Int(millis / 1000), tv_nsec: Int(millis % 1000) * 1_000_000)
        _ = [time, time].withUnsafeBufferPointer { utimensat(AT_FDCWD, url.path, $0.baseAddress, AT_SYMLINK_NOFOLLOW) }
    }

    /// 全部内容写完后调用，返回最外层的文件和文件夹。
    package func finish() throws -> [URL] {
        try write(Data())
        guard current == targets.count, handle < 0 else { throw SyncError.malformed }
        // 链接最后才创建，前面的写入不可能经过它们。
        for link in links {
            try FileManager.default.createDirectory(at: link.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard symlink(link.target, link.url.path) == 0 else { throw SyncError.sourceUnavailable }
        }
        // 往文件夹里写东西会改变它的修改时间，所以从里到外最后再设。
        for target in targets.reversed() where target.item.isDirectory { setModified(target.url, target.item.modifiedMillis) }
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: workspace, to: destination)
        return topLevel
    }

    package func discard() {
        if handle >= 0 { close(handle) }
        handle = -1
        try? FileManager.default.removeItem(at: workspace)
    }
}
