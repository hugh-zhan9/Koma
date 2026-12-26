import Foundation

public enum CaptureFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case heif = "HEIF"
    case raw = "RAW"
    case proRAW = "ProRAW"

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .heif: return "HEIC"
        case .raw, .proRAW: return "DNG"
        }
    }

    public var isRaw: Bool {
        self == .raw || self == .proRAW
    }
}

public enum AspectRatio: String, Codable, Sendable, CaseIterable, Identifiable {
    case fourThree = "4:3"
    case threeTwo = "3:2"
    case sixteenNine = "16:9"
    case oneOne = "1:1"

    public var id: String { rawValue }

    /// Width / height ratio when holding the phone in portrait orientation.
    public var portraitWidthToHeight: Double {
        switch self {
        case .fourThree: return 3.0 / 4.0
        case .threeTwo: return 2.0 / 3.0
        case .sixteenNine: return 9.0 / 16.0
        case .oneOne: return 1.0
        }
    }
}

public struct PhotoMetadata: Codable, Sendable, Hashable {
    public var filename: String
    public var capturedAt: Date
    public var focalLength35mm: Int
    public var aperture: Double
    public var shutterSeconds: Double
    public var iso: Int
    public var evBias: Double
    public var fileSizeBytes: Int64
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var format: CaptureFormat
    public var aspectRatio: AspectRatio
    public var lensName: String
    public var deviceModel: String

    public init(
        filename: String,
        capturedAt: Date = Date(),
        focalLength35mm: Int = 24,
        aperture: Double = 1.78,
        shutterSeconds: Double = 1.0 / 125.0,
        iso: Int = 100,
        evBias: Double = 0.0,
        fileSizeBytes: Int64 = 0,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        format: CaptureFormat = .heif,
        aspectRatio: AspectRatio = .fourThree,
        lensName: String = "24mm f/1.8",
        deviceModel: String = "iPhone"
    ) {
        self.filename = filename
        self.capturedAt = capturedAt
        self.focalLength35mm = focalLength35mm
        self.aperture = aperture
        self.shutterSeconds = shutterSeconds
        self.iso = iso
        self.evBias = evBias
        self.fileSizeBytes = fileSizeBytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.format = format
        self.aspectRatio = aspectRatio
        self.lensName = lensName
        self.deviceModel = deviceModel
    }

    public var apertureDisplay: String {
        let rounded = (aperture * 10).rounded() / 10
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "f/%.0f", rounded)
        }
        return String(format: "f/%.1f", rounded)
    }

    public var shutterDisplay: String {
        guard shutterSeconds > 0 else { return "--" }
        if shutterSeconds >= 0.5 {
            if abs(shutterSeconds - shutterSeconds.rounded()) < 0.05 {
                return String(format: "%.0fs", shutterSeconds.rounded())
            }
            return String(format: "%.1fs", shutterSeconds)
        }
        let denominator = max(1, Int((1.0 / shutterSeconds).rounded()))
        return "1/\(denominator)s"
    }

    public var evDisplay: String {
        if abs(evBias) < 0.05 {
            return "0.0EV"
        }
        let sign = evBias > 0 ? "+" : "-"
        return String(format: "%@%.1fEV", sign, abs(evBias))
    }

    public var fileSizeDisplay: String {
        guard fileSizeBytes > 0 else { return "--" }
        let mb = Double(fileSizeBytes) / (1024.0 * 1024.0)
        if mb >= 0.1 {
            return String(format: "%.1f MB", mb)
        }
        let kb = max(1.0, Double(fileSizeBytes) / 1024.0)
        return String(format: "%.0f KB", kb)
    }

    public var telemetryLine: String {
        "\(focalLength35mm)mm · \(apertureDisplay) · \(shutterDisplay) · ISO \(iso) · \(evDisplay)"
    }

    public var dimensionsLine: String {
        if pixelWidth > 0 && pixelHeight > 0 {
            return "\(fileSizeDisplay) · \(pixelWidth)×\(pixelHeight)"
        }
        return fileSizeDisplay
    }

    public var quartzDateStamp: String {
        let calendar = Calendar(identifier: .gregorian)
        let comps = calendar.dateComponents([.year, .month, .day], from: capturedAt)
        let year = (comps.year ?? 2026) % 100
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "'%02d %02d %02d", year, month, day)
    }
}

public struct RollItem: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var metadata: PhotoMetadata
    public var recipeID: UUID?
    public var recipeShortCode: String
    public var recipeName: String
    public var adjustments: RecipeAdjustments
    public var frameOptions: FrameOptions
    public var originalFileName: String
    public var thumbnailFileName: String
    public var isFavorite: Bool
    public var photosAssetIdentifier: String?

    public init(
        id: UUID = UUID(),
        metadata: PhotoMetadata,
        recipeID: UUID? = nil,
        recipeShortCode: String = "RAW",
        recipeName: String = "Original",
        adjustments: RecipeAdjustments = .identity,
        frameOptions: FrameOptions = .none,
        originalFileName: String,
        thumbnailFileName: String,
        isFavorite: Bool = false,
        photosAssetIdentifier: String? = nil
    ) {
        self.id = id
        self.metadata = metadata
        self.recipeID = recipeID
        self.recipeShortCode = recipeShortCode
        self.recipeName = recipeName
        self.adjustments = adjustments
        self.frameOptions = frameOptions
        self.originalFileName = originalFileName
        self.thumbnailFileName = thumbnailFileName
        self.isFavorite = isFavorite
        self.photosAssetIdentifier = photosAssetIdentifier
    }
}
