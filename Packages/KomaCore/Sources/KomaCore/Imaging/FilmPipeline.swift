import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers

public final class FilmPipeline: @unchecked Sendable {
    public let context: CIContext
    private let lutDirectory: URL
    private let lock = NSLock()
    private var cubes: [String: CubeLUT] = [:]

    private static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef", "srw", "raw"
    ]

    public init(context: CIContext? = nil, lutDirectory: URL? = nil) {
        self.context = context ?? CIContext()
        self.lutDirectory = lutDirectory ?? RecipeStore().lutDirectory
    }

    /// Loads a photo from disk, decoding `.dng`/RAW files through `CIRAWFilter`
    /// with full quality, gamut mapping, extended dynamic range headroom, and EXIF orientation,
    /// while HEIC/JPEG files load via `CIImage(contentsOf:options:[.applyOrientationProperty: true])`.
    public static func loadCIImage(from url: URL) -> CIImage? {
        if rawExtensions.contains(url.pathExtension.lowercased()),
           let rawImage = decodeRAW(url: url) {
            return rawImage
        }
        return CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
    }

    /// Loads an image from in-memory data, automatically routing RAW/DNG payloads through `CIRAWFilter`.
    public static func loadCIImage(from data: Data, isRAW: Bool = false) -> CIImage? {
        let detectedType = imageTypeIdentifier(for: data)
        let shouldDecodeRAW = isRAW || isRAWTypeIdentifier(detectedType)
        if shouldDecodeRAW, let rawImage = decodeRAW(data: data, identifierHint: detectedType) {
            return rawImage
        }
        return CIImage(data: data, options: [.applyOrientationProperty: true])
    }

    public func apply(
        to input: CIImage,
        parameters: RecipeParameters,
        aspectRatio: AspectRatio? = nil,
        isLivePreview: Bool = false,
        grainSeed: Float = 0.0
    ) -> CIImage {
        guard !input.extent.isEmpty else { return input }

        let p = parameters.clamped()
        // An unbounded generator has no intrinsic photo size. Sample one pixel at the origin.
        var extent = input.extent.isInfinite ? CGRect(x: 0, y: 0, width: 1, height: 1) : input.extent
        if let aspectRatio {
            let portrait = aspectRatio.portraitWidthToHeight
            let ratio = extent.width > extent.height ? 1 / portrait : portrait
            let width = min(extent.width, extent.height * ratio)
            let height = min(extent.height, extent.width / ratio)
            extent = CGRect(
                x: extent.midX - width / 2,
                y: extent.midY - height / 2,
                width: width,
                height: height
            )
        }
        var image = input.cropped(to: extent)

        // Stage 1: Linear exposure & white balance (operates cleanly on RAW EDR headroom > 1.0).
        if p.exposureEV != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: p.exposureEV])
        }
        if p.temperatureShift != 0 || p.tintShift != 0 {
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + p.temperatureShift, y: p.tintShift),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }
        if p.highlights < 0 || p.shadows != 0 {
            let highlightAmount = min(1.0, max(0.0, 1.0 + p.highlights))
            image = image.clampedToExtent().applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": highlightAmount,
                "inputShadowAmount": p.shadows
            ]).cropped(to: extent)
        }

        // Keep channels independent until the panchromatic mix, even for a zero-saturation stock.
        let saturation = p.isMonochrome ? 1.0 : p.saturation
        if p.contrast != 1 || saturation != 1 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: p.contrast,
                kCIInputSaturationKey: saturation
            ])
        }
        if p.isMonochrome {
            let mix = CIVector(x: 0.34, y: 0.54, z: 0.12, w: 0)
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": mix,
                "inputGVector": mix,
                "inputBVector": mix
            ])
        }

        let positiveHighlightLift = max(0.0, p.highlights)
        let needsToneCurve = p.fade > 0 || p.contrast != 1 || positiveHighlightLift > 0
        let needsSplitTone = p.warmHighlightAmount != 0 || p.coolShadowAmount != 0
        let needsLUT = p.lutFileName != nil && p.lutIntensity > 0

        // Clamp to [0, 1] before polynomial, spline, or 3D LUT stages so EDR/wide-gamut values
        // never trigger cubic inversion, LUT wrap, or NaN artifacts.
        if needsToneCurve || needsSplitTone || needsLUT {
            image = image.applyingFilter("CIColorClamp")
        }

        if p.fade > 0 || p.contrast != 1 {
            let y3 = min(0.94, 0.766 + positiveHighlightLift * 0.12)
            let y4 = min(1.0, 0.985 + positiveHighlightLift * 0.015)
            image = image.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: p.fade),
                "inputPoint1": CIVector(x: 0.25, y: 0.23 + p.fade * 0.44),
                "inputPoint2": CIVector(x: 0.5, y: 0.5 + p.fade * 0.1),
                "inputPoint3": CIVector(x: 0.75, y: y3),
                "inputPoint4": CIVector(x: 1, y: y4)
            ])
        } else if positiveHighlightLift > 0 {
            image = image.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25),
                "inputPoint2": CIVector(x: 0.5, y: 0.5),
                "inputPoint3": CIVector(x: 0.75, y: min(0.92, 0.75 + positiveHighlightLift * 0.12)),
                "inputPoint4": CIVector(x: 1, y: 1)
            ])
        }

        if needsSplitTone {
            // x(1-x) tapers each shift smoothly to zero at black and white.
            func coefficients(_ warmth: Double, _ coolness: Double) -> CIVector {
                let warm = warmth * p.warmHighlightAmount
                let cool = coolness * p.coolShadowAmount
                return CIVector(x: 0, y: 1 - cool, z: warm + 2 * cool, w: -warm - cool)
            }
            image = image.applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": coefficients(0.30, 0.20),
                "inputGreenCoefficients": coefficients(0.06, -0.04),
                "inputBlueCoefficients": coefficients(-0.32, -0.32)
            ]).applyingFilter("CIColorClamp")
        }

        if let name = p.lutFileName, p.lutIntensity > 0 {
            do {
                let cube = try lock.withLock {
                    if let cached = cubes[name] { return cached }
                    let parsed = try CubeLUTParser.parse(url: lutDirectory.appendingPathComponent(name))
                    cubes[name] = parsed
                    return parsed
                }
                let mapped = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                    "inputCubeDimension": cube.dimension,
                    "inputCubeData": cube.cubeData,
                    "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!
                ])
                image = p.lutIntensity == 1 ? mapped : image.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: mapped,
                    kCIInputTimeKey: p.lutIntensity
                ])
            } catch {
                Logger().error("Cannot apply LUT \(name): \(error)")
            }
        }

        let shortSide = min(extent.width, extent.height)

        // Stage 2: Smooth two-component optical halation (inner orange core + outer crimson scatter).
        if p.halationAmount > 0.01 {
            image = applyHalation(to: image, extent: extent, shortSide: shortSide, amount: p.halationAmount, isLivePreview: isLivePreview)
        }

        // Stage 3: Resolution-independent organic silver-halide grain (normalized to 1080p reference).
        if p.grainAmount > 0.01 {
            image = applyGrain(
                to: image,
                extent: extent,
                shortSide: shortSide,
                amount: p.grainAmount,
                size: p.grainSize,
                grainSeed: grainSeed
            )
        }

        // Stage 4: Optical lens vignette.
        if p.vignetteIntensity > 0.01 {
            image = image.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: p.vignetteIntensity,
                kCIInputRadiusKey: 1.5
            ])
        }

        return image.cropped(to: extent)
    }

    /// Real-time GPU focus peaking overlay for manual focus assist (live preview only).
    /// Highlights crisp high-frequency in-focus edges with a warm amber overlay while leaving flat areas untouched.
    public func applyFocusPeaking(to input: CIImage, intensity: Float = 0.85) -> CIImage {
        let extent = input.extent
        guard !extent.isEmpty, !extent.isInfinite else { return input }
        let clampedIntensity = max(0, min(1, intensity))
        guard clampedIntensity > 0.001 else { return input }

        // Evaluate edges in perceptual sRGB tone space so midtone and low-light subjects
        // (portraits, architecture, foliage) peak with true human-eye contrast sensitivity.
        let srgb = input.applyingFilter("CILinearToSRGBToneCurve")
        let lumaVector = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        let luma = srgb.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": lumaVector,
            "inputGVector": lumaVector,
            "inputBVector": lumaVector,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
        ])

        // Crop strictly to extent before clamping so frame borders never produce false peaking lines.
        let edges = luma
            .cropped(to: extent)
            .clampedToExtent()
            .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.8])
            .cropped(to: extent)

        // Threshold rejects soft out-of-focus gradients and retains crisp focal-plane edges.
        let threshold: CGFloat = 0.30
        let slope: CGFloat = 5.5
        let maskVector = CIVector(x: 0.2126 * slope, y: 0.7152 * slope, z: 0.0722 * slope, w: 0)
        let maskBias = -threshold * slope
        var mask = edges
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": maskVector,
                "inputGVector": maskVector,
                "inputBVector": maskVector,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: maskBias, y: maskBias, z: maskBias, w: 1)
            ])
            .applyingFilter("CIColorClamp")
            .cropped(to: extent)

        // Crisp 1-2px dilation ensures peaking contours remain clearly legible on 3x Retina viewfinders.
        let dilateRadius = max(1.0, min(2.0, min(extent.width, extent.height) / 720.0))
        mask = mask
            .clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: dilateRadius])
            .cropped(to: extent)

        // Premultiplied warm amber overlay (linear RGB ~ (1.0, 0.42, 0.03) -> crisp Leica amber).
        let alphaScale = CGFloat(clampedIntensity)
        let overlay = mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1.0 * alphaScale, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0.42 * alphaScale, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0.03 * alphaScale, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: alphaScale, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
        ])

        return overlay.composited(over: input).cropped(to: extent)
    }

    /// Real-time GPU highlight clipping (zebra) overlay for exposure monitoring (live preview only).
    /// Renders subtle diagonal warning stripes strictly over pixels exceeding the luminance threshold.
    public func applyHighlightZebra(to input: CIImage, threshold: Float = 0.96) -> CIImage {
        let extent = input.extent
        guard !extent.isEmpty, !extent.isInfinite else { return input }
        let clampedThreshold = CGFloat(max(0.05, min(0.999, threshold)))

        // Threshold in perceptual sRGB luminance so 0.96 aligns with 96 IRE / display clipping.
        let srgb = input.applyingFilter("CILinearToSRGBToneCurve")
        let transitionWidth: CGFloat = 0.015
        let slope = 1.0 / transitionWidth
        let lumaSlope = CIVector(x: 0.2126 * slope, y: 0.7152 * slope, z: 0.0722 * slope, w: 0)
        let bias = -(clampedThreshold - transitionWidth * 0.5) * slope
        let mask = srgb
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": lumaSlope,
                "inputGVector": lumaSlope,
                "inputBVector": lumaSlope,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1)
            ])
            .applyingFilter("CIColorClamp")
            .cropped(to: extent)

        let shortSide = min(extent.width, extent.height)
        let stripeWidth = max(4.0, shortSide * 0.009)
        let stripesFilter = CIFilter.stripesGenerator()
        stripesFilter.center = CGPoint(x: extent.midX, y: extent.midY)
        stripesFilter.color0 = CIColor(red: 0.86, green: 0.24, blue: 0.16, alpha: 0.62)
        stripesFilter.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        stripesFilter.width = Float(stripeWidth)
        stripesFilter.sharpness = 0.92

        guard let rawStripes = stripesFilter.outputImage else { return input }
        let diagonalStripes = rawStripes
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 4))
            .cropped(to: extent)

        let stripedInput = diagonalStripes.composited(over: input).cropped(to: extent)
        return stripedInput.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: input,
            kCIInputMaskImageKey: mask
        ]).cropped(to: extent)
    }

    public func renderCGImage(
        from input: CIImage,
        parameters: RecipeParameters,
        aspectRatio: AspectRatio? = nil
    ) -> CGImage? {
        let output = apply(to: input, parameters: parameters, aspectRatio: aspectRatio)
        guard !output.extent.isEmpty, !output.extent.isInfinite else { return nil }
        return context.createCGImage(output, from: output.extent)
    }

    public func clearLUTCache() {
        lock.withLock { cubes.removeAll() }
    }

    // MARK: - Optical Effects

    private func applyHalation(
        to image: CIImage,
        extent: CGRect,
        shortSide: CGFloat,
        amount: Double,
        isLivePreview: Bool
    ) -> CIImage {
        let knee: Double = 0.76
        let invSpan = 1.0 / (1.0 - knee)
        let luma = CIVector(x: 0.2126 * invSpan, y: 0.7152 * invSpan, z: 0.0722 * invSpan, w: 0)
        let bias = -knee * invSpan

        let highlights = image
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": luma,
                "inputGVector": luma,
                "inputBVector": luma,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1)
            ])
            .applyingFilter("CIColorClamp")
            .cropped(to: extent)

        // Pad over infinite opaque black before blurring so alpha remains 1.0 and border highlights
        // do not artificially double-glow at frame edges.
        let blackPad = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))

        if isLivePreview {
            let strength = amount * 0.48
            let tinted = highlights.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: strength * 0.19, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: strength * 0.05, w: 0)
            ])
            let sigma = max(1.0, Double(shortSide) * 0.0085)
            let glow = tinted
                .composited(over: blackPad)
                .applyingGaussianBlur(sigma: sigma)
                .cropped(to: extent)
            return glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        }

        // Still render: combine a tight warm-orange core with a wider deep-crimson emulsion scatter.
        let innerStrength = amount * 0.32
        let outerStrength = amount * 0.26

        let innerCore = highlights
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: innerStrength, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: innerStrength * 0.24, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: innerStrength * 0.06, w: 0)
            ])
            .composited(over: blackPad)
            .applyingGaussianBlur(sigma: max(1.0, Double(shortSide) * 0.0045))
            .cropped(to: extent)

        let outerTinted = highlights.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: outerStrength, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: outerStrength * 0.11, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: outerStrength * 0.03, w: 0)
        ])

        let outerSigma = max(1.8, Double(shortSide) * 0.0135)
        let outerScatter: CIImage
        if shortSide > 1800 {
            // Smooth 2x down/upsample keeps 12MP/48MP wide scatter fast and completely free of blocky artifacts.
            let half = outerTinted
                .transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
                .composited(over: blackPad)
                .applyingGaussianBlur(sigma: outerSigma * 0.5)
            outerScatter = half
                .applyingFilter("CIBicubicScaleTransform", parameters: [kCIInputScaleKey: 2.0])
                .cropped(to: extent)
        } else {
            outerScatter = outerTinted
                .composited(over: blackPad)
                .applyingGaussianBlur(sigma: outerSigma)
                .cropped(to: extent)
        }

        let combinedGlow = innerCore
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: outerScatter])
            .cropped(to: extent)
        return combinedGlow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
    }

    private func applyGrain(
        to image: CIImage,
        extent: CGRect,
        shortSide: CGFloat,
        amount: Double,
        size: Double,
        grainSeed: Float
    ) -> CIImage {
        let noise = CIFilter.randomGenerator().outputImage!
        let mix = CIVector(x: 0.25, y: 0.5, z: 0.25, w: 0)
        let seed = CGFloat(grainSeed)

        // Normalize grain particle scale against a 1080p reference frame so 1080p live preview,
        // 12MP stills, and 48MP stills exhibit matching perceptual film grain texture.
        let resolutionScale = max(0.5, shortSide / 1080.0)
        let effectiveScale = CGFloat(size) * resolutionScale
        let transform = CGAffineTransform(scaleX: effectiveScale, y: effectiveScale)
            .translatedBy(x: seed * 127, y: seed * 251)

        var grain = noise
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": mix,
                "inputGVector": mix,
                "inputBVector": mix,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: amount * 0.55)
            ])
            .transformed(by: transform)

        // Light optical softening on upscaled high-MP grain prevents blocky square noise texels.
        if effectiveScale > 1.25 {
            let blurSigma = min(1.8, Double(effectiveScale - 1.0) * 0.28)
            grain = grain.applyingGaussianBlur(sigma: blurSigma)
        }

        return grain
            .cropped(to: extent)
            .applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
    }

    // MARK: - RAW / DNG Decoding

    private static func decodeRAW(url: URL) -> CIImage? {
        guard let filter = CIRAWFilter(imageURL: url) else { return nil }
        return configureAndOutput(filter)
    }

    private static func decodeRAW(data: Data, identifierHint: String?) -> CIImage? {
        let hint = identifierHint ?? UTType.rawImage.identifier
        guard let filter = CIRAWFilter(imageData: data, identifierHint: hint) else { return nil }
        return configureAndOutput(filter)
    }

    private static func configureAndOutput(_ filter: CIRAWFilter) -> CIImage? {
        filter.isDraftModeEnabled = false
        filter.isGamutMappingEnabled = true
        filter.extendedDynamicRangeAmount = 1.0
        if #available(iOS 26.0, macOS 26.0, *) {
            if filter.isHighlightRecoverySupported {
                filter.isHighlightRecoveryEnabled = true
            }
        }
        if let rawOrientation = (filter.properties[kCGImagePropertyOrientation as String] as? NSNumber)?.uint32Value,
           let orientation = CGImagePropertyOrientation(rawValue: rawOrientation) {
            filter.orientation = orientation
        }
        guard let output = filter.outputImage, !output.extent.isEmpty, !output.extent.isInfinite else {
            return nil
        }
        if output.extent.origin != .zero {
            return output.transformed(by: CGAffineTransform(
                translationX: -output.extent.origin.x,
                y: -output.extent.origin.y
            ))
        }
        return output
    }

    private static func imageTypeIdentifier(for data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceGetType(source) as String?
    }

    private static func isRAWTypeIdentifier(_ identifier: String?) -> Bool {
        guard let identifier, let type = UTType(identifier) else { return false }
        return type.conforms(to: .rawImage)
    }
}
