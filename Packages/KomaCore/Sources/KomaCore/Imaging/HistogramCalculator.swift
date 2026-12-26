import CoreImage

public struct HistogramData: Sendable, Equatable {
    public let bins: [Float]
    public let redBins: [Float]
    public let greenBins: [Float]
    public let blueBins: [Float]
    public let clippedHighlightRatio: Float
    public let clippedShadowRatio: Float

    public init(
        bins: [Float],
        redBins: [Float],
        greenBins: [Float],
        blueBins: [Float],
        clippedHighlightRatio: Float = 0,
        clippedShadowRatio: Float = 0
    ) {
        self.bins = bins
        self.redBins = redBins
        self.greenBins = greenBins
        self.blueBins = blueBins
        self.clippedHighlightRatio = clippedHighlightRatio
        self.clippedShadowRatio = clippedShadowRatio
    }

    public static let empty: HistogramData = {
        let zeros = [Float](repeating: 0, count: 64)
        return HistogramData(
            bins: zeros,
            redBins: zeros,
            greenBins: zeros,
            blueBins: zeros,
            clippedHighlightRatio: 0,
            clippedShadowRatio: 0
        )
    }()
}

public final class HistogramCalculator: @unchecked Sendable {
    private static let binCount = 64
    private let context: CIContext

    public init(context: CIContext) {
        self.context = context
    }

    public func compute(from image: CIImage) -> HistogramData {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite else { return .empty }
        let scale = min(1, 160 / max(extent.width, extent.height))
        let sample = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        // Bin luminance per pixel. Combining RGB counts would lose channel correlations.
        let luma = sample.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        ])
        let colors = histogram(sample)
        let brightness = histogram(luma)

        func rawCounts(_ floats: [Float], channel: Int) -> [Float] {
            stride(from: channel, to: floats.count, by: 4).map { value in
                let sample = floats[value]
                return sample.isFinite ? max(0, sample) : 0
            }
        }

        func normalized(_ counts: [Float]) -> [Float] {
            let peak = counts.max() ?? 0
            guard peak > 1e-6 else { return [Float](repeating: 0, count: Self.binCount) }
            return counts.map { min(1, max(0, $0 / peak)) }
        }

        let lumaRaw = rawCounts(brightness, channel: 0)
        let total = lumaRaw.reduce(0, +)
        let clippedHighlightRatio: Float
        let clippedShadowRatio: Float
        if total > 1e-6 {
            clippedHighlightRatio = min(1, max(0, lumaRaw[Self.binCount - 1] / total))
            clippedShadowRatio = min(1, max(0, lumaRaw[0] / total))
        } else {
            clippedHighlightRatio = 0
            clippedShadowRatio = 0
        }

        return HistogramData(
            bins: normalized(lumaRaw),
            redBins: normalized(rawCounts(colors, channel: 0)),
            greenBins: normalized(rawCounts(colors, channel: 1)),
            blueBins: normalized(rawCounts(colors, channel: 2)),
            clippedHighlightRatio: clippedHighlightRatio,
            clippedShadowRatio: clippedShadowRatio
        )
    }

    private func histogram(_ image: CIImage) -> [Float] {
        let output = image.applyingFilter("CIAreaHistogram", parameters: [
            kCIInputExtentKey: CIVector(cgRect: image.extent),
            "inputCount": Self.binCount,
            kCIInputScaleKey: 1
        ])
        var floats = [Float](repeating: 0, count: Self.binCount * 4)
        // A histogram stores independent counts in alpha. Preserve RGB even where that count is zero.
        context.render(
            output.settingAlphaOne(in: output.extent),
            toBitmap: &floats,
            rowBytes: Self.binCount * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: Self.binCount, height: 1),
            format: .RGBAf,
            colorSpace: nil
        )
        return floats
    }
}
