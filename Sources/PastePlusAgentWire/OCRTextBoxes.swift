import CoreGraphics
import Foundation
import ImageIO
import Vision

/// 一行识别结果，坐标为左上角原点、0...1 归一化。
public struct OCRTextBox: Equatable, Codable, Sendable {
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
}

/// 带坐标的逐行文字识别。
///
/// Vision 在进程内第一次识别时会加载约 40MB 的识别 / 语言纠错模型且不再卸载，
/// 所以主程序把识别交给随包的 `pasteplus` 辅助进程（隐藏子命令 `helperSubcommand`），
/// 进程退出后这部分内存随之归还系统；`recognize(in:)` 只在辅助进程里以及找不到辅助进程时的兜底中使用。
public enum OCRTextBoxRecognizer {
    public static let helperSubcommand = "__ocr-boxes"

    public static func recognize(in image: CGImage) -> [OCRTextBox] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let desiredLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        if let supported = try? request.supportedRecognitionLanguages() {
            let supportedSet = Set(supported)
            let filtered = desiredLanguages.filter { supportedSet.contains($0) }
            if !filtered.isEmpty {
                request.recognitionLanguages = filtered
            }
        }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
            let box = observation.boundingBox
            // Vision 是左下角原点，转成左上角原点。
            return OCRTextBox(
                text: text,
                x: Double(box.minX),
                y: Double(1.0 - box.maxY),
                width: Double(box.width),
                height: Double(box.height)
            )
        }
    }

    public static func encode(_ boxes: [OCRTextBox]) -> Data {
        (try? JSONEncoder().encode(boxes)) ?? Data("[]".utf8)
    }

    public static func decode(_ data: Data) -> [OCRTextBox]? {
        try? JSONDecoder().decode([OCRTextBox].self, from: data)
    }

    /// 辅助进程入口：`pasteplus __ocr-boxes <image-path>`，识别结果以 JSON 写到标准输出。
    /// 不是这个子命令时返回 nil，交给正常的 CLI 流程。
    public static func runHelperCommandIfRequested(_ arguments: [String]) -> Int32? {
        let args = Array(arguments.dropFirst())
        guard args.first == helperSubcommand else { return nil }
        guard args.count == 2 else {
            FileHandle.standardError.write(Data("usage: pasteplus \(helperSubcommand) <image-path>\n".utf8))
            return 2
        }
        let url = URL(fileURLWithPath: args[1])
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            FileHandle.standardError.write(Data("unable to read image\n".utf8))
            return 1
        }
        FileHandle.standardOutput.write(encode(recognize(in: image)))
        return 0
    }
}
