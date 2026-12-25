import Foundation

/// 目标分页纵横比：用于长截图/长网页智能分页导出。
public enum LongImagePageAspectRatio: String, CaseIterable, Codable, Sendable, Identifiable {
    case threeByFour = "3x4"
    case fourByFive = "4x5"
    case nineBySixteen = "9x16"
    case a4Portrait = "a4"
    case oneByOne = "1x1"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .threeByFour: return "3:4"
        case .fourByFive: return "4:5"
        case .nineBySixteen: return "9:16"
        case .a4Portrait: return "A4"
        case .oneByOne: return "1:1"
        }
    }

    public var title: String {
        switch self {
        case .threeByFour: return L("3:4 社交卡片", "3:4 Social")
        case .fourByFive: return L("4:5 长卡片", "4:5 Portrait")
        case .nineBySixteen: return L("9:16 手机屏", "9:16 Mobile")
        case .a4Portrait: return L("A4 文档", "A4 Doc")
        case .oneByOne: return L("1:1 方图", "1:1 Square")
        }
    }

    public func heightForWidth(_ width: Int) -> Int {
        let clampedWidth = max(1, width)
        let ratio: Double
        switch self {
        case .threeByFour:
            ratio = 4.0 / 3.0
        case .fourByFive:
            ratio = 5.0 / 4.0
        case .nineBySixteen:
            ratio = 16.0 / 9.0
        case .a4Portrait:
            ratio = 1.41421356
        case .oneByOne:
            ratio = 1.0
        }
        return max(1, Int((Double(clampedWidth) * ratio).rounded()))
    }
}

/// 长图分页切片（像素坐标系，原点在左上角，覆盖 `[startY, endY)`）。
public struct LongImagePageSlice: Equatable, Sendable, Identifiable {
    public var index: Int
    public var startY: Int
    public var height: Int

    public var id: Int { index }
    public var pageNumber: Int { index + 1 }
    public var endY: Int { startY + height }

    public init(index: Int, startY: Int, height: Int) {
        self.index = index
        self.startY = max(0, startY)
        self.height = max(0, height)
    }
}

/// 纯核心长图智能分页规划器：优先在空白行谷底处切分，避免把一行文字或图标拦腰截断。
public enum LongImagePagePlanner {
    /// 计算每行像素能量（0...1），兼容 RGBA8 与 BGRA8 像素布局。
    /// 高对比文字行与水平边框具有更高能量，纯色/平滑留白行接近 0。
    /// 逐像素热点：安装包按体积优化，这里单独保持速度优先。
    @_optimize(speed)
    public static func computeRowEnergyProfile(
        pixels: UnsafeBufferPointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> [Double] {
        guard width > 0, height > 0, bytesPerRow >= width * 4 else {
            return []
        }
        let requiredBytes = (height - 1) * bytesPerRow + width * 4
        guard pixels.count >= requiredBytes else {
            return []
        }

        let sampleStride = max(1, width / 256)
        let sampleCount = (width + sampleStride - 1) / sampleStride
        var rawEnergies = [Double](repeating: 0, count: height)
        var previousRowLuma = [Double](repeating: 0, count: sampleCount)
        var currentRowLuma = [Double](repeating: 0, count: sampleCount)

        let inv255Quarter = 0.25 / 255.0

        for y in 0..<height {
            let rowBase = y * bytesPerRow

            var rowMin = 1.0
            var rowMax = 0.0
            var horizDiffSum = 0.0
            var horizSamples = 0
            var vertDiffSum = 0.0
            var vertSamples = 0
            var prevX = 0.0
            var hasPrevX = false
            var colIndex = 0

            var x = 0
            while x < width {
                let idx = rowBase + x * 4
                let luma = (Double(pixels[idx]) + 2.0 * Double(pixels[idx + 1]) + Double(pixels[idx + 2])) * inv255Quarter
                currentRowLuma[colIndex] = luma
                if luma < rowMin { rowMin = luma }
                if luma > rowMax { rowMax = luma }

                if hasPrevX {
                    horizDiffSum += abs(luma - prevX)
                    horizSamples += 1
                }
                prevX = luma
                hasPrevX = true

                if y > 0 {
                    vertDiffSum += abs(luma - previousRowLuma[colIndex])
                    vertSamples += 1
                }

                x += sampleStride
                colIndex += 1
            }

            let meanHoriz = horizSamples > 0 ? horizDiffSum / Double(horizSamples) : 0
            let meanVert = vertSamples > 0 ? vertDiffSum / Double(vertSamples) : 0
            let rowRange = max(0, rowMax - rowMin)
            rawEnergies[y] = meanHoriz + 0.5 * meanVert + 0.35 * rowRange
            swap(&previousRowLuma, &currentRowLuma)
        }

        // 3 行平滑滤波，削弱单像素噪点，突显连续留白带
        var smoothed = [Double](repeating: 0, count: height)
        var maxEnergy = 0.0
        for y in 0..<height {
            let prev = rawEnergies[max(0, y - 1)]
            let curr = rawEnergies[y]
            let next = rawEnergies[min(height - 1, y + 1)]
            let value = (prev + 2.0 * curr + next) * 0.25
            smoothed[y] = value
            if value > maxEnergy {
                maxEnergy = value
            }
        }

        guard maxEnergy > 1e-9 else {
            return [Double](repeating: 0, count: height)
        }
        return smoothed.map { min(max($0 / maxEnergy, 0), 1) }
    }

    /// 依据目标纵横比与行能量曲线规划连续且不截断文字的切片列表。
    public static func planPages(
        imageWidth: Int,
        imageHeight: Int,
        rowEnergies: [Double],
        aspect: LongImagePageAspectRatio = .threeByFour,
        searchWindowFraction: Double = 0.18,
        minimumSliceHeightFraction: Double = 0.35
    ) -> [LongImagePageSlice] {
        guard imageWidth > 0, imageHeight > 0 else {
            return []
        }

        let targetH = max(64, aspect.heightForWidth(imageWidth))
        if imageHeight <= Int((Double(targetH) * 1.12).rounded()) {
            return [LongImagePageSlice(index: 0, startY: 0, height: imageHeight)]
        }

        let safeWindowFraction = searchWindowFraction.isFinite ? searchWindowFraction : 0.18
        let safeMinSliceFraction = minimumSliceHeightFraction.isFinite ? minimumSliceHeightFraction : 0.35
        let windowFraction = min(max(safeWindowFraction, 0.02), 0.45)
        let minSliceFraction = min(max(safeMinSliceFraction, 0.15), 0.85)
        let searchRadius = max(8, Int((Double(targetH) * windowFraction).rounded()))
        let minSlice = min(targetH, max(32, Int((Double(targetH) * minSliceFraction).rounded())))

        var slices: [LongImagePageSlice] = []
        var currentY = 0
        var pageIndex = 0

        while currentY < imageHeight {
            let remaining = imageHeight - currentY
            if remaining <= Int((Double(targetH) * (1.0 + windowFraction)).rounded()) || remaining <= minSlice {
                slices.append(LongImagePageSlice(index: pageIndex, startY: currentY, height: remaining))
                break
            }

            let nominalCut = currentY + targetH
            let minCut = max(currentY + minSlice, nominalCut - searchRadius)
            let maxRemaining = max(minSlice, remaining)
            let maxCutByTail = imageHeight - min(minSlice, maxRemaining)
            let maxCut = min(maxCutByTail, nominalCut + searchRadius)

            let cutY: Int
            if maxCut <= minCut {
                cutY = min(max(nominalCut, currentY + 1), imageHeight - 1)
            } else {
                var bestY = min(max(nominalCut, minCut), maxCut)
                var bestScore = Double.greatestFiniteMagnitude
                let radiusDenom = Double(max(1, searchRadius))

                for y in minCut...maxCut {
                    let energy = localBandEnergy(rowEnergies: rowEnergies, row: y, totalHeight: imageHeight)
                    let distancePenalty = 0.015 * abs(Double(y - nominalCut)) / radiusDenom
                    let score = energy + distancePenalty
                    if score < bestScore {
                        bestScore = score
                        bestY = y
                    }
                }
                cutY = bestY
            }

            let sliceHeight = cutY - currentY
            if sliceHeight <= 0 {
                slices.append(LongImagePageSlice(index: pageIndex, startY: currentY, height: remaining))
                break
            }

            slices.append(LongImagePageSlice(index: pageIndex, startY: currentY, height: sliceHeight))
            currentY = cutY
            pageIndex += 1
        }

        return slices
    }

    private static func localBandEnergy(rowEnergies: [Double], row: Int, totalHeight: Int) -> Double {
        guard !rowEnergies.isEmpty, rowEnergies.count == totalHeight else {
            return 0
        }
        let low = max(0, row - 2)
        let high = min(totalHeight - 1, row + 2)
        var sum = 0.0
        var count = 0
        for idx in low...high {
            let energy = rowEnergies[idx]
            if energy.isFinite {
                sum += energy
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }
}
