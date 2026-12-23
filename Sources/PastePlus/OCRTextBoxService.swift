import CoreGraphics
import Foundation
import ImageIO
import PastePlusAgentWire
import UniformTypeIdentifiers

/// 实时文本用不了时的备用识别（见 `ScreenshotOCRService.recognizeLines`），平时不会走到。
///
/// Vision 在我们自己的进程里识别前要先编译模型，换了应用版本或图片尺寸都会重来，一次几十秒；
/// 所以只要实时文本可用就不要直接调用这里。
///
/// 识别放在随包的 `pasteplus` 辅助进程里做：Vision 模型约 40MB，留在主进程里会一直不释放，
/// 放到子进程后识别完随进程退出归还；Vision 崩溃也不会带崩主程序。
/// 只有找不到或启动不了辅助进程（如 `swift build` 直接运行）时才退回进程内识别。
enum OCRTextBoxService {
    /// Vision 遇到新版本二进制或新的图片尺寸档位时要先编译模型，单次约 15–40 秒（进程内识别也一样），
    /// 超时必须留足，否则编译到一半被杀，下次还得重来。
    private static let helperTimeoutSeconds: TimeInterval = 90

    private enum HelperOutcome {
        case recognized([OCRTextBox])
        /// 辅助进程跑了但超时或出错：不再进程内重试，重试同样要编译模型且会把 40MB 模型留在主进程。
        case failed
        case unavailable
    }

    /// 同步执行，调用方需在后台线程。
    nonisolated static func recognize(in image: CGImage) -> [OCRTextBox] {
        switch recognizeInHelper(image) {
        case .recognized(let boxes):
            return boxes
        case .failed:
            return []
        case .unavailable:
            return OCRTextBoxRecognizer.recognize(in: image)
        }
    }

    private nonisolated static var helperURL: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/pasteplus")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private nonisolated static func recognizeInHelper(_ image: CGImage) -> HelperOutcome {
        guard let helperURL else { return .unavailable }
        let startedAt = CFAbsoluteTimeGetCurrent()

        // 截图内容只写到当前用户私有的临时目录，权限 0600，用完立即删除。
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasteplus-ocr-\(UUID().uuidString).tiff")
        guard FileManager.default.createFile(
            atPath: imageURL.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        ) else { return .unavailable }
        defer { try? FileManager.default.removeItem(at: imageURL) }
        // 未压缩 TIFF 编码最快，图片只在本机临时中转。
        guard let destination = CGImageDestinationCreateWithURL(
            imageURL as CFURL,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else { return .unavailable }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return .unavailable }

        let process = Process()
        process.executableURL = helperURL
        process.arguments = [OCRTextBoxRecognizer.helperSubcommand, imageURL.path]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            DiagnosticLogger.warn(.screenshot, "ocr helper launch failed: \(error.localizedDescription); using in-process OCR")
            return .unavailable
        }

        let watchdog = DispatchWorkItem { [weak process] in
            if let process, process.isRunning {
                process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + helperTimeoutSeconds, execute: watchdog)
        // 边读边等，输出较多时也不会因管道写满卡住子进程。
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        guard process.terminationReason == .exit, process.terminationStatus == 0,
              let boxes = OCRTextBoxRecognizer.decode(output) else {
            DiagnosticLogger.warn(
                .screenshot,
                "ocr helper failed status=\(process.terminationStatus) reason=\(process.terminationReason.rawValue) ms=\(elapsedMs)"
            )
            return .failed
        }
        DiagnosticLogger.info(.screenshot, "ocr helper lines=\(boxes.count) ms=\(elapsedMs)")
        return .recognized(boxes)
    }
}
