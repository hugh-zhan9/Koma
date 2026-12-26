import Foundation

public enum CanisterStripeStyle: String, Codable, Sendable, CaseIterable {
    case classicBand
    case multiStripe
    case splitBlock
    case minimalDark
}

public struct CanisterPalette: Codable, Sendable, Hashable {
    public var bodyPrimaryHex: String
    public var bodySecondaryHex: String
    public var accentHex: String
    public var labelTextHex: String
    public var stripeStyle: CanisterStripeStyle

    public init(
        bodyPrimaryHex: String,
        bodySecondaryHex: String,
        accentHex: String,
        labelTextHex: String,
        stripeStyle: CanisterStripeStyle = .classicBand
    ) {
        self.bodyPrimaryHex = bodyPrimaryHex
        self.bodySecondaryHex = bodySecondaryHex
        self.accentHex = accentHex
        self.labelTextHex = labelTextHex
        self.stripeStyle = stripeStyle
    }
}

public struct RecipeParameters: Codable, Sendable, Hashable {
    public var exposureEV: Double
    public var contrast: Double
    public var saturation: Double
    public var temperatureShift: Double
    public var tintShift: Double
    public var highlights: Double
    public var shadows: Double
    public var fade: Double
    public var warmHighlightAmount: Double
    public var coolShadowAmount: Double
    public var grainAmount: Double
    public var grainSize: Double
    public var halationAmount: Double
    public var vignetteIntensity: Double
    public var isMonochrome: Bool
    public var lutFileName: String?
    public var lutIntensity: Double

    public init(
        exposureEV: Double = 0.0,
        contrast: Double = 1.0,
        saturation: Double = 1.0,
        temperatureShift: Double = 0.0,
        tintShift: Double = 0.0,
        highlights: Double = 0.0,
        shadows: Double = 0.0,
        fade: Double = 0.0,
        warmHighlightAmount: Double = 0.0,
        coolShadowAmount: Double = 0.0,
        grainAmount: Double = 0.15,
        grainSize: Double = 1.0,
        halationAmount: Double = 0.0,
        vignetteIntensity: Double = 0.12,
        isMonochrome: Bool = false,
        lutFileName: String? = nil,
        lutIntensity: Double = 1.0
    ) {
        self.exposureEV = exposureEV
        self.contrast = contrast
        self.saturation = saturation
        self.temperatureShift = temperatureShift
        self.tintShift = tintShift
        self.highlights = highlights
        self.shadows = shadows
        self.fade = fade
        self.warmHighlightAmount = warmHighlightAmount
        self.coolShadowAmount = coolShadowAmount
        self.grainAmount = grainAmount
        self.grainSize = grainSize
        self.halationAmount = halationAmount
        self.vignetteIntensity = vignetteIntensity
        self.isMonochrome = isMonochrome
        self.lutFileName = lutFileName
        self.lutIntensity = lutIntensity
    }

    public static let neutral = RecipeParameters(
        grainAmount: 0.0,
        vignetteIntensity: 0.0
    )

    public func clamped() -> RecipeParameters {
        RecipeParameters(
            exposureEV: Self.clamp(exposureEV, -2.0, 2.0),
            contrast: Self.clamp(contrast, 0.55, 1.6),
            saturation: Self.clamp(saturation, 0.0, 1.8),
            temperatureShift: Self.clamp(temperatureShift, -2000, 2000),
            tintShift: Self.clamp(tintShift, -60, 60),
            highlights: Self.clamp(highlights, -1.0, 1.0),
            shadows: Self.clamp(shadows, -1.0, 1.0),
            fade: Self.clamp(fade, 0.0, 0.25),
            warmHighlightAmount: Self.clamp(warmHighlightAmount, -1.0, 1.0),
            coolShadowAmount: Self.clamp(coolShadowAmount, -1.0, 1.0),
            grainAmount: Self.clamp(grainAmount, 0.0, 1.0),
            grainSize: Self.clamp(grainSize, 0.5, 2.5),
            halationAmount: Self.clamp(halationAmount, 0.0, 1.0),
            vignetteIntensity: Self.clamp(vignetteIntensity, 0.0, 1.0),
            isMonochrome: isMonochrome,
            lutFileName: lutFileName,
            lutIntensity: Self.clamp(lutIntensity, 0.0, 1.0)
        )
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}

public struct RecipeAdjustments: Codable, Sendable, Hashable {
    public var exposureDelta: Double
    public var contrastDelta: Double
    public var saturationDelta: Double
    public var temperatureDelta: Double
    public var highlightsDelta: Double
    public var shadowsDelta: Double
    public var fadeDelta: Double
    public var grainDelta: Double
    public var halationDelta: Double
    public var vignetteDelta: Double

    public init(
        exposureDelta: Double = 0.0,
        contrastDelta: Double = 0.0,
        saturationDelta: Double = 0.0,
        temperatureDelta: Double = 0.0,
        highlightsDelta: Double = 0.0,
        shadowsDelta: Double = 0.0,
        fadeDelta: Double = 0.0,
        grainDelta: Double = 0.0,
        halationDelta: Double = 0.0,
        vignetteDelta: Double = 0.0
    ) {
        self.exposureDelta = exposureDelta
        self.contrastDelta = contrastDelta
        self.saturationDelta = saturationDelta
        self.temperatureDelta = temperatureDelta
        self.highlightsDelta = highlightsDelta
        self.shadowsDelta = shadowsDelta
        self.fadeDelta = fadeDelta
        self.grainDelta = grainDelta
        self.halationDelta = halationDelta
        self.vignetteDelta = vignetteDelta
    }

    public static let identity = RecipeAdjustments()

    public var isIdentity: Bool {
        abs(exposureDelta) < 0.001 &&
        abs(contrastDelta) < 0.001 &&
        abs(saturationDelta) < 0.001 &&
        abs(temperatureDelta) < 1.0 &&
        abs(highlightsDelta) < 0.001 &&
        abs(shadowsDelta) < 0.001 &&
        abs(fadeDelta) < 0.001 &&
        abs(grainDelta) < 0.001 &&
        abs(halationDelta) < 0.001 &&
        abs(vignetteDelta) < 0.001
    }

    public func applied(to base: RecipeParameters) -> RecipeParameters {
        var result = base
        result.exposureEV += exposureDelta
        result.contrast += contrastDelta
        result.saturation += saturationDelta
        result.temperatureShift += temperatureDelta
        result.highlights += highlightsDelta
        result.shadows += shadowsDelta
        result.fade += fadeDelta
        result.grainAmount += grainDelta
        result.halationAmount += halationDelta
        result.vignetteIntensity += vignetteDelta
        return result.clamped()
    }
}

public struct FilmRecipe: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var slug: String
    public var name: String
    public var shortCode: String
    public var filmBase: String
    public var isoLabel: String
    public var exposures: Int
    public var isFavorite: Bool
    public var isBuiltIn: Bool
    public var canister: CanisterPalette
    public var parameters: RecipeParameters
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        slug: String,
        name: String,
        shortCode: String,
        filmBase: String,
        isoLabel: String = "400",
        exposures: Int = 36,
        isFavorite: Bool = false,
        isBuiltIn: Bool = false,
        canister: CanisterPalette,
        parameters: RecipeParameters,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.slug = slug
        self.name = name
        self.shortCode = shortCode
        self.filmBase = filmBase
        self.isoLabel = isoLabel
        self.exposures = exposures
        self.isFavorite = isFavorite
        self.isBuiltIn = isBuiltIn
        self.canister = canister
        self.parameters = parameters.clamped()
        self.createdAt = createdAt
    }

    public static let builtInCatalog: [FilmRecipe] = [
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000001")!,
            slug: "ricoh-positive",
            name: "RICOH",
            shortCode: "GR",
            filmBase: "Classic Chrome",
            isoLabel: "200",
            exposures: 36,
            isFavorite: false,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#2F4353",
                bodySecondaryHex: "#EDEBE6",
                accentHex: "#B54A35",
                labelTextHex: "#1E2226",
                stripeStyle: .classicBand
            ),
            parameters: RecipeParameters(
                exposureEV: -0.08,
                contrast: 1.16,
                saturation: 0.90,
                temperatureShift: -140,
                tintShift: -3,
                highlights: -0.18,
                shadows: -0.12,
                fade: 0.03,
                warmHighlightAmount: 0.06,
                coolShadowAmount: 0.22,
                grainAmount: 0.16,
                grainSize: 0.9,
                halationAmount: 0.0,
                vignetteIntensity: 0.22
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_001)
        ),
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000002")!,
            slug: "aurea-nostalgic",
            name: "Aurea",
            shortCode: "NN",
            filmBase: "Nostalgic Neg.",
            isoLabel: "160",
            exposures: 36,
            isFavorite: true,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#D4A048",
                bodySecondaryHex: "#F1E3C2",
                accentHex: "#A86C24",
                labelTextHex: "#2C2214",
                stripeStyle: .multiStripe
            ),
            parameters: RecipeParameters(
                exposureEV: 0.08,
                contrast: 1.04,
                saturation: 1.06,
                temperatureShift: 420,
                tintShift: 6,
                highlights: -0.12,
                shadows: 0.16,
                fade: 0.06,
                warmHighlightAmount: 0.34,
                coolShadowAmount: -0.10,
                grainAmount: 0.18,
                grainSize: 1.0,
                halationAmount: 0.08,
                vignetteIntensity: 0.16
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_002)
        ),
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000003")!,
            slug: "nino-neg",
            name: "Nino Neg",
            shortCode: "CC",
            filmBase: "Classic Chrome",
            isoLabel: "400",
            exposures: 36,
            isFavorite: true,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#2A4A3E",
                bodySecondaryHex: "#F0ECE2",
                accentHex: "#C65A32",
                labelTextHex: "#1D2421",
                stripeStyle: .splitBlock
            ),
            parameters: RecipeParameters(
                exposureEV: 0.0,
                contrast: 1.10,
                saturation: 0.84,
                temperatureShift: 120,
                tintShift: -8,
                highlights: -0.22,
                shadows: 0.08,
                fade: 0.05,
                warmHighlightAmount: 0.14,
                coolShadowAmount: 0.18,
                grainAmount: 0.24,
                grainSize: 1.1,
                halationAmount: 0.0,
                vignetteIntensity: 0.18
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_003)
        ),
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000004")!,
            slug: "portra-400",
            name: "Portra 400",
            shortCode: "P4",
            filmBase: "Color Negative",
            isoLabel: "400",
            exposures: 36,
            isFavorite: true,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#E5B454",
                bodySecondaryHex: "#F5F0E4",
                accentHex: "#B54128",
                labelTextHex: "#211B13",
                stripeStyle: .classicBand
            ),
            parameters: RecipeParameters(
                exposureEV: 0.14,
                contrast: 0.96,
                saturation: 0.98,
                temperatureShift: 260,
                tintShift: 4,
                highlights: -0.15,
                shadows: 0.24,
                fade: 0.05,
                warmHighlightAmount: 0.24,
                coolShadowAmount: 0.04,
                grainAmount: 0.20,
                grainSize: 1.0,
                halationAmount: 0.04,
                vignetteIntensity: 0.12
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_004)
        ),
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000005")!,
            slug: "cine-800t",
            name: "Cine 800T",
            shortCode: "8T",
            filmBase: "Tungsten",
            isoLabel: "800",
            exposures: 36,
            isFavorite: false,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#232931",
                bodySecondaryHex: "#D84231",
                accentHex: "#F0C45A",
                labelTextHex: "#F7F4EE",
                stripeStyle: .splitBlock
            ),
            parameters: RecipeParameters(
                exposureEV: -0.05,
                contrast: 1.14,
                saturation: 1.05,
                temperatureShift: -620,
                tintShift: -6,
                highlights: -0.10,
                shadows: 0.06,
                fade: 0.04,
                warmHighlightAmount: 0.16,
                coolShadowAmount: 0.42,
                grainAmount: 0.30,
                grainSize: 1.25,
                halationAmount: 0.48,
                vignetteIntensity: 0.24
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_005)
        ),
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000006")!,
            slug: "pro-400h",
            name: "Pro 400H",
            shortCode: "4H",
            filmBase: "Color Negative",
            isoLabel: "400",
            exposures: 36,
            isFavorite: false,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#7EA89F",
                bodySecondaryHex: "#F2F4F1",
                accentHex: "#3C6E63",
                labelTextHex: "#1C2926",
                stripeStyle: .multiStripe
            ),
            parameters: RecipeParameters(
                exposureEV: 0.18,
                contrast: 0.94,
                saturation: 0.92,
                temperatureShift: -180,
                tintShift: -12,
                highlights: -0.08,
                shadows: 0.26,
                fade: 0.06,
                warmHighlightAmount: -0.10,
                coolShadowAmount: 0.20,
                grainAmount: 0.18,
                grainSize: 0.95,
                halationAmount: 0.0,
                vignetteIntensity: 0.10
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_006)
        ),
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000007")!,
            slug: "gold-200",
            name: "Gold 200",
            shortCode: "G2",
            filmBase: "Nostalgic Neg.",
            isoLabel: "200",
            exposures: 36,
            isFavorite: false,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#E8B730",
                bodySecondaryHex: "#1E1D1B",
                accentHex: "#D1462F",
                labelTextHex: "#1A1816",
                stripeStyle: .classicBand
            ),
            parameters: RecipeParameters(
                exposureEV: 0.05,
                contrast: 1.08,
                saturation: 1.14,
                temperatureShift: 480,
                tintShift: 8,
                highlights: -0.08,
                shadows: 0.10,
                fade: 0.03,
                warmHighlightAmount: 0.30,
                coolShadowAmount: -0.06,
                grainAmount: 0.22,
                grainSize: 1.05,
                halationAmount: 0.05,
                vignetteIntensity: 0.15
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_007)
        ),
        FilmRecipe(
            id: UUID(uuidString: "A1000001-4B5C-4D6E-8F01-000000000008")!,
            slug: "trix-400",
            name: "Tri-X 400",
            shortCode: "TX",
            filmBase: "Monochrome",
            isoLabel: "400",
            exposures: 36,
            isFavorite: false,
            isBuiltIn: true,
            canister: CanisterPalette(
                bodyPrimaryHex: "#1B1B1B",
                bodySecondaryHex: "#D8D6D0",
                accentHex: "#C99A3B",
                labelTextHex: "#F5F4F0",
                stripeStyle: .minimalDark
            ),
            parameters: RecipeParameters(
                exposureEV: 0.0,
                contrast: 1.24,
                saturation: 0.0,
                temperatureShift: 0,
                tintShift: 0,
                highlights: -0.10,
                shadows: -0.08,
                fade: 0.04,
                warmHighlightAmount: 0.0,
                coolShadowAmount: 0.0,
                grainAmount: 0.36,
                grainSize: 1.25,
                halationAmount: 0.0,
                vignetteIntensity: 0.24,
                isMonochrome: true
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_008)
        ),
    ]
}
