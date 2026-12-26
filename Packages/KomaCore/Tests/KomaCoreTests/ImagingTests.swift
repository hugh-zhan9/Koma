import CoreImage
import Foundation
import KomaCore
import Testing

let identityCube = """
    # red is the fast axis
    TITLE "Test #1" # comment
    LUT_3D_SIZE 2

    0 0 0
    1 0 0
    0 1 0
    1 1 0
    0 0 1
    1 0 1
    0 1 1
    1 1 1 # white
    """

struct CubeLUTTests {
    @Test func orderAndAlpha() throws {
        let cube = try CubeLUTParser.parse(identityCube.replacingOccurrences(of: "\n", with: "\r\n"))
        #expect(cube.title == "Test #1")
        #expect(cube.dimension == 2)
        #expect(cube.cubeData.count == 8 * 4 * MemoryLayout<Float>.size)
        let values = cube.cubeData.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        for i in 0..<8 {
            let expected: [Float] = [Float(i & 1), Float((i >> 1) & 1), Float(i >> 2), 1]
            #expect(Array(values[(4 * i)..<(4 * i + 4)]) == expected)
        }
    }

    @Test func domain() throws {
        let header = "DOMAIN_MIN -1 0 1\nDOMAIN_MAX 3 10 3\nLUT_3D_SIZE 2\n"
        let cube = try CubeLUTParser.parse(header + String(repeating: "0 5e0 2.5\n", count: 8))
        let values = cube.cubeData.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(Array(values.prefix(4)) == [0.25, 0.5, 0.75, 1])
    }

    @Test func utf8BOMAndCRLFAndHigherDimension() throws {
        let size = 4
        var lines = ["\u{FEFF}TITLE \"Bom Test\"", "LUT_3D_SIZE \(size)"]
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    lines.append("\(Float(r) / 3) \(Float(g) / 3) \(Float(b) / 3)")
                }
            }
        }
        let cube = try CubeLUTParser.parse(lines.joined(separator: "\r\n"))
        #expect(cube.title == "Bom Test")
        #expect(cube.dimension == size)
        #expect(cube.cubeData.count == size * size * size * 4 * MemoryLayout<Float>.size)
    }

    @Test(arguments: [
        "", "LUT_3D_SIZE 1", "LUT_3D_SIZE 66", "LUT_3D_SIZE foo", "LUT_3D_SIZE 2\n0 0 0",
        identityCube + "\n1 1 1", "DOMAIN_MAX 0 1 1\n" + identityCube,
        "LUT_1D_SIZE 2\n" + identityCube, "LUT_3D_SIZE 2\n" + identityCube,
        identityCube.replacingOccurrences(of: "0 1 0", with: "0 nope 0"),
        identityCube.replacingOccurrences(of: "0 1 0", with: "0 nan 0"),
        identityCube.replacingOccurrences(of: "0 1 0", with: "0 0")
    ])
    func malformed(_ text: String) {
        #expect(throws: CubeLUTError.self) { try CubeLUTParser.parse(text) }
    }
}

let testContext = CIContext()
let testBounds = CGRect(x: 0, y: 0, width: 320, height: 240)

func solid(_ color: CIColor, in bounds: CGRect = testBounds) -> CIImage {
    CIImage(color: color).cropped(to: bounds)
}

func pixels(_ image: CIImage) -> [UInt8] {
    let rowBytes = Int(image.extent.width) * 4
    var result = [UInt8](repeating: 0, count: rowBytes * Int(image.extent.height))
    testContext.render(image, toBitmap: &result, rowBytes: rowBytes, bounds: image.extent,
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    return result
}

struct FilmPipelineTests {
    let pipeline = FilmPipeline(context: testContext)

    @Test func builtInCatalog() throws {
        #expect(FilmRecipe.builtInCatalog.count == 8)
        let image = solid(CIColor(red: 0.68, green: 0.53, blue: 0.35))
        for recipe in FilmRecipe.builtInCatalog {
            let output = try #require(pipeline.renderCGImage(from: image, parameters: recipe.parameters))
            #expect(output.width == 320 && output.height == 240)
            let bytes = pixels(CIImage(cgImage: output))
            let center = (120 * 320 + 160) * 4
            #expect(bytes[center + 3] == 255)
            #expect((1...254).contains(bytes[center]), "\(recipe.name)")
        }
    }

    @Test func panchromaticMix() {
        var p = RecipeParameters.neutral
        p.isMonochrome = true
        p.saturation = 0
        let output = pipeline.apply(to: solid(.red), parameters: p)
        let rgb = pixels(output)
        #expect(abs(Int(rgb[0]) - Int(rgb[1])) <= 1)
        #expect(abs(Int(rgb[0]) - Int(rgb[2])) <= 1)
        #expect((155...160).contains(rgb[0])) // 0.34 in linear sRGB
    }

    @Test(arguments: AspectRatio.allCases)
    func centeredCrop(_ ratio: AspectRatio) {
        for portrait in [true, false] {
            let rect = CGRect(x: 12, y: -20, width: portrait ? 360 : 480, height: portrait ? 480 : 360)
            let image = pipeline.apply(to: solid(.white, in: rect), parameters: .neutral, aspectRatio: ratio)
            let target = portrait ? ratio.portraitWidthToHeight : 1 / ratio.portraitWidthToHeight
            #expect(abs(image.extent.width / image.extent.height - target) < 1e-9)
            #expect(image.extent.midX == rect.midX && image.extent.midY == rect.midY)
            #expect(image.extent.width == rect.width || image.extent.height == rect.height)
        }
    }

    @Test func cubeAndCache() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "swap.cube")
        let swapped = identityCube.replacingOccurrences(of: "\n1 0 0", with: "\n0 0 1")
        try swapped.write(to: url, atomically: true, encoding: .utf8)
        let pipeline = FilmPipeline(context: testContext, lutDirectory: directory)
        var p = RecipeParameters.neutral
        p.lutFileName = url.lastPathComponent
        let input = solid(.red)
        let mapped = pixels(pipeline.apply(to: input, parameters: p))
        #expect(mapped[2] >= 254 && mapped[0] <= 1)
        try identityCube.write(to: url, atomically: true, encoding: .utf8)
        p.lutIntensity = 0.5
        let mixed = pixels(pipeline.apply(to: input, parameters: p))
        #expect((185...190).contains(mixed[0]) && (185...190).contains(mixed[2]))
        pipeline.clearLUTCache()
        let restored = pixels(pipeline.apply(to: input, parameters: p))
        #expect(restored[0] >= 254 && restored[2] <= 1)
    }

    @Test func halationAndGrain() {
        let highlight = solid(.white, in: CGRect(x: 160, y: 0, width: 160, height: 240))
        let input = highlight.composited(over: solid(.black))
        var p = RecipeParameters.neutral
        p.halationAmount = 1
        for live in [false, true] {
            let output = pipeline.apply(to: input, parameters: p, isLivePreview: live)
            #expect(output.extent == testBounds)
            let bytes = pixels(output)
            let edge = (120 * 320 + 159) * 4
            #expect(bytes[edge] > bytes[edge + 1] && bytes[edge + 1] > bytes[edge + 2])
            #expect(bytes[0] == 0)
        }
        p.grainAmount = 0.5
        let gray = solid(CIColor(red: 0.5, green: 0.5, blue: 0.5))
        let output = pipeline.apply(to: gray, parameters: p, grainSeed: 8)
        #expect(output.extent == testBounds)
        let grain = pixels(output)
        #expect(Set(stride(from: 0, to: 800, by: 4).map { grain[$0] }).count > 5)
        #expect(grain != pixels(pipeline.apply(to: gray, parameters: p, grainSeed: 9)))
    }

    @Test func builtInRecipesArePhotographicallyDistinct() throws {
        // Multi-patch synthetic color checker: shadow, skin, sky, foliage, neutral mid, bright highlight.
        let chartBounds = CGRect(x: 0, y: 0, width: 240, height: 160)
        let patches: [(CGRect, CIColor)] = [
            (CGRect(x: 0, y: 0, width: 80, height: 80), CIColor(red: 0.12, green: 0.11, blue: 0.13)),
            (CGRect(x: 80, y: 0, width: 80, height: 80), CIColor(red: 0.76, green: 0.56, blue: 0.44)),
            (CGRect(x: 160, y: 0, width: 80, height: 80), CIColor(red: 0.25, green: 0.52, blue: 0.82)),
            (CGRect(x: 0, y: 80, width: 80, height: 80), CIColor(red: 0.26, green: 0.54, blue: 0.28)),
            (CGRect(x: 80, y: 80, width: 80, height: 80), CIColor(red: 0.50, green: 0.50, blue: 0.50)),
            (CGRect(x: 160, y: 80, width: 80, height: 80), CIColor(red: 0.96, green: 0.95, blue: 0.93))
        ]
        var chart = solid(.black, in: chartBounds)
        for (rect, color) in patches {
            chart = solid(color, in: rect).composited(over: chart)
        }

        var signatures: [(String, [Double])] = []
        for recipe in FilmRecipe.builtInCatalog {
            var deterministic = recipe.parameters
            deterministic.grainAmount = 0
            let graded = pipeline.apply(to: chart, parameters: deterministic)
            #expect(graded.extent == chartBounds)
            let bytes = pixels(graded)
            var patchAverages: [Double] = []
            for (rect, _) in patches {
                let sampleX = Int(rect.midX)
                let sampleY = Int(rect.midY)
                let idx = (sampleY * Int(chartBounds.width) + sampleX) * 4
                #expect(bytes[idx + 3] == 255)
                patchAverages.append(contentsOf: [Double(bytes[idx]), Double(bytes[idx + 1]), Double(bytes[idx + 2])])
            }
            if recipe.parameters.isMonochrome {
                for pIndex in stride(from: 0, to: patchAverages.count, by: 3) {
                    #expect(abs(patchAverages[pIndex] - patchAverages[pIndex + 1]) <= 1)
                    #expect(abs(patchAverages[pIndex + 1] - patchAverages[pIndex + 2]) <= 1)
                }
            }
            signatures.append((recipe.name, patchAverages))
        }

        for i in 0..<signatures.count {
            for j in (i + 1)..<signatures.count {
                let a = signatures[i].1
                let b = signatures[j].1
                let meanDiff = zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Double(a.count)
                #expect(meanDiff > 2.5, "\(signatures[i].0) and \(signatures[j].0) are too similar (\(meanDiff))")
            }
        }
    }

    @Test func positiveHighlightsAndEDRHeadroomStaySafe() {
        // Simulate extended dynamic range RAW values > 1.0 entering FilmPipeline.
        let hdrBounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        let hdr = solid(CIColor(red: 2.4, green: 2.2, blue: 2.0), in: hdrBounds)
        for recipe in FilmRecipe.builtInCatalog {
            var p = recipe.parameters
            p.exposureEV = -1.0
            p.grainAmount = 0
            let bytes = pixels(pipeline.apply(to: hdr, parameters: p))
            // Must remain bright, never wrapping or inverting to black under cubic split-toning.
            #expect(bytes[0] > 140 && bytes[1] > 120 && bytes[2] > 100 && bytes[3] == 255, "\(recipe.name)")
        }

        // Positive highlights adjustment should lift upper tones cleanly.
        let bright = solid(CIColor(red: 0.72, green: 0.72, blue: 0.72), in: hdrBounds)
        var lifted = RecipeParameters.neutral
        lifted.highlights = 0.8
        let baseBytes = pixels(pipeline.apply(to: bright, parameters: .neutral))
        let liftBytes = pixels(pipeline.apply(to: bright, parameters: lifted))
        #expect(liftBytes[0] > baseBytes[0])
    }

    @Test func resolutionIndependentGrainScaling() {
        var p = RecipeParameters.neutral
        p.grainAmount = 0.65
        p.grainSize = 1.0

        let lowBounds = CGRect(x: 0, y: 0, width: 540, height: 540)
        let highBounds = CGRect(x: 0, y: 0, width: 2160, height: 2160)
        let lowOut = pipeline.apply(to: solid(CIColor(red: 0.5, green: 0.5, blue: 0.5), in: lowBounds), parameters: p, grainSeed: 3)
        let highOut = pipeline.apply(to: solid(CIColor(red: 0.5, green: 0.5, blue: 0.5), in: highBounds), parameters: p, grainSeed: 3)

        // Compare a 256×256 ROI on high-res vs its downsampled 2× counterpart to verify grain is scaled
        // into multi-pixel clusters on high-MP frames rather than vanishing into 1px noise.
        let roi = CGRect(x: 200, y: 200, width: 256, height: 256)
        let highBytes = pixels(highOut.cropped(to: roi))
        var adjacentDiffSum = 0.0
        var distantDiffSum = 0.0
        var count = 0
        for y in 0..<256 {
            for x in 0..<(256 - 8) {
                let idx = (y * 256 + x) * 4
                let nextIdx = (y * 256 + x + 1) * 4
                let farIdx = (y * 256 + x + 8) * 4
                adjacentDiffSum += abs(Double(highBytes[idx]) - Double(highBytes[nextIdx]))
                distantDiffSum += abs(Double(highBytes[idx]) - Double(highBytes[farIdx]))
                count += 1
            }
        }
        let adjacentMean = adjacentDiffSum / Double(count)
        let distantMean = distantDiffSum / Double(count)
        #expect(distantMean > 2.0)
        // Scaled grain creates spatial correlation over neighboring pixels (adjacent diff < distant diff).
        #expect(adjacentMean < distantMean * 0.75)

        let lowBytes = pixels(lowOut.cropped(to: CGRect(x: 100, y: 100, width: 128, height: 128)))
        #expect(Set(stride(from: 0, to: lowBytes.count, by: 4).map { lowBytes[$0] }).count > 10)
    }

    @Test func focusPeakingHighlightsSharpEdgesOnly() {
        let flat = solid(CIColor(red: 0.45, green: 0.45, blue: 0.45))
        let flatPeaked = pipeline.applyFocusPeaking(to: flat, intensity: 0.85)
        #expect(flatPeaked.extent == testBounds)
        #expect(pixels(flatPeaked) == pixels(flat))

        // Even a pure white frame must have zero false peaking artifacts along frame borders.
        let allWhite = solid(.white)
        #expect(pixels(pipeline.applyFocusPeaking(to: allWhite, intensity: 0.9)) == pixels(allWhite))

        let sharp = solid(.white, in: CGRect(x: 160, y: 0, width: 160, height: 240)).composited(over: solid(.black))
        let zeroIntensity = pipeline.applyFocusPeaking(to: sharp, intensity: 0)
        #expect(pixels(zeroIntensity) == pixels(sharp))

        // Sharp black/white vertical edge at x = 160 vs out-of-focus blurred edge.
        let blurred = sharp.clampedToExtent().applyingGaussianBlur(sigma: 10).cropped(to: testBounds)

        let sharpPeaked = pixels(pipeline.applyFocusPeaking(to: sharp, intensity: 0.9))
        let blurredPeaked = pixels(pipeline.applyFocusPeaking(to: blurred, intensity: 0.9))

        func countAmberPixels(_ bytes: [UInt8]) -> Int {
            var hits = 0
            for idx in stride(from: 0, to: bytes.count, by: 4) {
                let r = Int(bytes[idx])
                let g = Int(bytes[idx + 1])
                let b = Int(bytes[idx + 2])
                if r > 180 && (r - b) > 80 && r > g && g > b {
                    hits += 1
                }
            }
            return hits
        }

        let sharpAmber = countAmberPixels(sharpPeaked)
        let blurredAmber = countAmberPixels(blurredPeaked)
        #expect(sharpAmber >= 200)
        #expect(blurredAmber == 0)

        // Flat interior far from edge must stay pure black (untouched).
        let farBlack = (120 * 320 + 20) * 4
        #expect(sharpPeaked[farBlack] == 0 && sharpPeaked[farBlack + 1] == 0 && sharpPeaked[farBlack + 2] == 0)

        #expect(pipeline.applyFocusPeaking(to: CIImage.empty()).extent.isEmpty)
    }

    @Test func highlightZebraMarksClippedAreasOnly() {
        let midGray = solid(CIColor(red: 0.5, green: 0.5, blue: 0.5))
        let midOut = pipeline.applyHighlightZebra(to: midGray, threshold: 0.96)
        #expect(midOut.extent == testBounds)
        #expect(pixels(midOut) == pixels(midGray))

        let clipped = solid(.white)
        let zebraOut = pipeline.applyHighlightZebra(to: clipped, threshold: 0.96)
        #expect(zebraOut.extent == testBounds)
        let zebraBytes = pixels(zebraOut)
        var stripePixels = 0
        var whitePixels = 0
        for idx in stride(from: 0, to: zebraBytes.count, by: 4) {
            let r = Int(zebraBytes[idx])
            let g = Int(zebraBytes[idx + 1])
            let b = Int(zebraBytes[idx + 2])
            if r == 255 && g == 255 && b == 255 {
                whitePixels += 1
            } else if r > g + 25 && r > b + 25 {
                stripePixels += 1
            }
        }
        // Diagonal zebra must alternate tinted warning stripes and untouched white bands.
        #expect(stripePixels > 5_000)
        #expect(whitePixels > 5_000)

        // Threshold sensitivity: sRGB 0.90 stays untouched at 0.96 but triggers at 0.85.
        let nearWhite = solid(CIColor(red: 0.90, green: 0.90, blue: 0.90))
        let highThresholdBytes = pixels(pipeline.applyHighlightZebra(to: nearWhite, threshold: 0.96))
        let lowThresholdBytes = pixels(pipeline.applyHighlightZebra(to: nearWhite, threshold: 0.85))
        #expect(highThresholdBytes == pixels(nearWhite))
        #expect(lowThresholdBytes != pixels(nearWhite))

        #expect(pipeline.applyHighlightZebra(to: CIImage.empty()).extent.isEmpty)
    }

    @Test func rawAndStandardImageLoadingAndFallback() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        let sourceCG = try #require(testContext.createCGImage(solid(CIColor(red: 0.7, green: 0.4, blue: 0.2), in: rect), from: rect))
        let orientedData = try jpeg(sourceCG, properties: [kCGImagePropertyOrientation: 6])

        // 1. Standard JPEG/HEIC file loading respects EXIF orientation.
        let jpgURL = dir.appending(path: "sample.jpg")
        try orientedData.write(to: jpgURL)
        let loadedJPG = try #require(FilmPipeline.loadCIImage(from: jpgURL))
        #expect(loadedJPG.extent.size == CGSize(width: 80, height: 120))

        // 2. .dng file routes through CIRAWFilter (with orientation & clean fallback) and preserves color/size.
        let dngURL = dir.appending(path: "capture.dng")
        try orientedData.write(to: dngURL)
        let loadedDNG = try #require(FilmPipeline.loadCIImage(from: dngURL))
        #expect(loadedDNG.extent.size == CGSize(width: 80, height: 120))

        // 3. In-memory Data loading supports both RAW flag and standard data.
        let loadedFromData = try #require(FilmPipeline.loadCIImage(from: orientedData, isRAW: true))
        #expect(loadedFromData.extent.size == CGSize(width: 80, height: 120))

        // 4. Corrupt .dng bytes fail gracefully (nil, no crash).
        let corruptDNG = dir.appending(path: "corrupt.dng")
        try Data("not-a-valid-dng".utf8).write(to: corruptDNG)
        #expect(FilmPipeline.loadCIImage(from: corruptDNG) == nil)
        #expect(FilmPipeline.loadCIImage(from: dir.appending(path: "missing.dng")) == nil)
    }
}

struct HistogramTests {
    @Test func channelPeaksAndClippingTelemetry() {
        let calculator = HistogramCalculator(context: testContext)
        let black = calculator.compute(from: solid(.black))
        let white = calculator.compute(from: solid(.white))
        let midGray = calculator.compute(from: solid(CIColor(red: 0.5, green: 0.5, blue: 0.5)))
        let red = calculator.compute(from: solid(.red))

        #expect(black.bins[0] == 1 && black.bins[63] == 0)
        #expect(black.clippedShadowRatio > 0.99 && black.clippedHighlightRatio < 0.01)

        #expect(white.bins[63] == 1 && white.bins[0] == 0)
        #expect(white.clippedHighlightRatio > 0.99 && white.clippedShadowRatio < 0.01)

        #expect(midGray.clippedHighlightRatio < 0.01 && midGray.clippedShadowRatio < 0.01)

        #expect(red.redBins[63] == 1 && red.blueBins[63] == 0)
        #expect(red.blueBins[0] == 1 && red.greenBins[0] == 1)
        #expect(red.bins[13] == 1)
        for bins in [red.bins, red.redBins, red.greenBins, red.blueBins] {
            #expect(bins.count == 64)
            #expect(bins.allSatisfy { (0...1).contains($0) })
        }

        // Mixed scene: 25% pure white + 15% pure black + 60% mid-gray.
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let mixed = solid(.white, in: CGRect(x: 0, y: 0, width: 50, height: 100))
            .composited(over: solid(.black, in: CGRect(x: 50, y: 0, width: 30, height: 100)))
            .composited(over: solid(CIColor(red: 0.5, green: 0.5, blue: 0.5), in: bounds))
        let mixedHist = calculator.compute(from: mixed)
        #expect(abs(mixedHist.clippedHighlightRatio - 0.25) < 0.03)
        #expect(abs(mixedHist.clippedShadowRatio - 0.15) < 0.03)

        // Default init maintains backwards compatibility with 0 clipping ratios.
        let zeros = [Float](repeating: 0, count: 64)
        let legacyInit = HistogramData(bins: zeros, redBins: zeros, greenBins: zeros, blueBins: zeros)
        #expect(legacyInit.clippedHighlightRatio == 0 && legacyInit.clippedShadowRatio == 0)
        #expect(calculator.compute(from: CIImage.empty()) == .empty)
    }
}
