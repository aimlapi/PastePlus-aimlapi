import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// 规范内容指纹：用来认出「同一份内容又从别的渠道回来了」。
///
/// 不能用历史记录的 `contentHash`：两个平台对链接的判定、图片的转码方式不同，同一份内容算出来不一样。
/// 图片和文件的指纹分两段，用点隔开：前一段是「族」，搬运工具改写之后通常还是一样的。
public enum SyncFingerprint {
    /// 两端必须用同一份空白字符表，系统自带的 trim 在 macOS 和 Windows 上范围不同。
    private static func isBlank(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200B, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    /// 统一换行、去掉首尾空白，和历史记录现有的处理一致。
    package static func canonicalText(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        var previousWasReturn = false
        for scalar in text.unicodeScalars {
            if scalar == "\n", previousWasReturn {
                previousWasReturn = false
                continue
            }
            previousWasReturn = scalar == "\r"
            scalars.append(previousWasReturn ? "\n" : scalar)
        }
        guard let first = scalars.firstIndex(where: { !isBlank($0) }),
              let last = scalars.lastIndex(where: { !isBlank($0) })
        else { return "" }
        return String(scalars[first...last])
    }

    public static func text(_ text: String) -> String {
        finish(Data("t|".utf8), Data(canonicalText(text).utf8))
    }

    /// 解码成像素后再算，同一张图存成 PNG 或 TIFF 得到同一个指纹。整屏截图约需几十毫秒，要放到后台执行。
    public static func image(_ data: Data) -> String? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              image.width > 0, image.height > 0, image.width <= 32768, image.height <= 32768,
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let (width, height) = (image.width, image.height)
        var pixels = Data(count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? self.pixels(width: width, height: height, rgba: pixels) : nil
    }

    package static func pixels(width: Int, height: Int, rgba: Data) -> String {
        "i\(width)x\(height).\(finish(Data("i|\(width)x\(height)|".utf8), rgba))"
    }

    /// 只看最外层的文件和文件夹。副本保留原修改时间，所以换了存放位置仍然是同一个指纹。
    /// 「族」不看修改时间：虚拟机之类的工具每搬一次都会换掉它。
    package static func files(_ items: [SyncFileItem]) -> String {
        func digest(_ describe: (SyncFileItem) -> String) -> String {
            let lines = items
                .filter { !$0.path.contains("/") }
                .map { "\($0.path.precomposedStringWithCanonicalMapping)|\($0.isDirectory ? "d" : describe($0))" }
                .sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
            return finish(Data("f|".utf8), Data(lines.joined(separator: "\n").utf8))
        }
        return "f\(digest { "\($0.size)" }.prefix(16)).\(digest { "\($0.size)|\($0.modifiedMillis / 1000)" })"
    }

    /// 图片的尺寸，或一批文件的名称和大小。文字没有。
    package static func family(of fingerprint: String) -> Substring? {
        fingerprint.firstIndex(of: ".").map { fingerprint[..<$0] }
    }

    private static func finish(_ label: Data, _ content: Data) -> String {
        Data(Data.syncSHA256(label, content).prefix(16)).syncHex
    }
}
