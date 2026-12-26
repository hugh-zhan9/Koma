import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ExportFormat: String, Sendable, CaseIterable {
    case heic
    case jpeg

    public var fileExtension: String {
        switch self {
        case .heic: return "HEIC"
        case .jpeg: return "JPG"
        }
    }

    var utTypeIdentifier: CFString {
        switch self {
        case .heic: return UTType.heic.identifier as CFString
        case .jpeg: return UTType.jpeg.identifier as CFString
        }
    }
}

public enum ImageExporter {
    public static func encodeImage(
        _ cgImage: CGImage,
        metadata: PhotoMetadata,
        recipeName: String? = nil,
        format: ExportFormat = .heic,
        quality: CGFloat = 0.95
    ) -> Data? {
        let properties = buildImageProperties(metadata: metadata, recipeName: recipeName, quality: quality)

        if format == .heic {
            if let heicData = encode(cgImage, type: UTType.heic.identifier as CFString, properties: properties) {
                return heicData
            }
            // Fall back cleanly to JPEG if the host lacks a HEIC encoder.
            return encode(cgImage, type: UTType.jpeg.identifier as CFString, properties: properties)
        }

        return encode(cgImage, type: UTType.jpeg.identifier as CFString, properties: properties)
    }

    public static func fileExtension(for encodedData: Data, fallback: ExportFormat = .jpeg) -> String {
        guard let source = CGImageSourceCreateWithData(encodedData as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else {
            return fallback.fileExtension
        }
        if type == UTType.heic.identifier || type == UTType.heif.identifier {
            return ExportFormat.heic.fileExtension
        }
        if type == UTType.jpeg.identifier {
            return ExportFormat.jpeg.fileExtension
        }
        return fallback.fileExtension
    }

    private static func encode(_ cgImage: CGImage, type: CFString, properties: CFDictionary) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, properties)
        guard CGImageDestinationFinalize(destination), data.length > 0 else {
            return nil
        }
        return data as Data
    }

    private static func buildImageProperties(
        metadata: PhotoMetadata,
        recipeName: String?,
        quality: CGFloat
    ) -> CFDictionary {
        let timestamp = formatEXIFTimestamp(metadata.capturedAt)
        let offset = formatEXIFTimezoneOffset(for: metadata.capturedAt)
        let model = metadata.deviceModel.trimmingCharacters(in: .whitespacesAndNewlines)

        var tiff: [CFString: Any] = [
            kCGImagePropertyTIFFMake: "Apple",
            kCGImagePropertyTIFFModel: model.isEmpty ? "iPhone" : model,
            kCGImagePropertyTIFFSoftware: "Koma",
            kCGImagePropertyTIFFDateTime: timestamp,
            kCGImagePropertyTIFFOrientation: 1
        ]
        // Keep TIFF metadata consistent with upright CGImage pixels.
        tiff[kCGImagePropertyTIFFXResolution] = 72
        tiff[kCGImagePropertyTIFFYResolution] = 72

        var exif: [CFString: Any] = [
            kCGImagePropertyExifDateTimeOriginal: timestamp,
            kCGImagePropertyExifDateTimeDigitized: timestamp,
            kCGImagePropertyExifOffsetTimeOriginal: offset,
            kCGImagePropertyExifOffsetTimeDigitized: offset,
            kCGImagePropertyExifExposureBiasValue: metadata.evBias
        ]

        let lens = metadata.lensName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !lens.isEmpty {
            exif[kCGImagePropertyExifLensModel] = lens
        }
        if metadata.focalLength35mm > 0 {
            exif[kCGImagePropertyExifFocalLenIn35mmFilm] = metadata.focalLength35mm
        }
        if metadata.aperture > 0 && metadata.aperture.isFinite {
            exif[kCGImagePropertyExifFNumber] = metadata.aperture
        }
        if metadata.shutterSeconds > 0 && metadata.shutterSeconds.isFinite {
            exif[kCGImagePropertyExifExposureTime] = metadata.shutterSeconds
        }
        if metadata.iso > 0 {
            exif[kCGImagePropertyExifISOSpeedRatings] = [metadata.iso]
        }

        let trimmedRecipe = recipeName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        exif[kCGImagePropertyExifUserComment] = trimmedRecipe.isEmpty
            ? "Shot with Koma"
            : "Koma Film Recipe: \(trimmedRecipe)"

        let clampedQuality = min(1.0, max(0.0, quality))
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: clampedQuality,
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyTIFFDictionary: tiff,
            kCGImagePropertyExifDictionary: exif
        ]
        return properties as CFDictionary
    }

    private static func formatEXIFTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func formatEXIFTimezoneOffset(for date: Date) -> String {
        let seconds = TimeZone.current.secondsFromGMT(for: date)
        let sign = seconds >= 0 ? "+" : "-"
        let absSeconds = abs(seconds)
        let hours = absSeconds / 3600
        let minutes = (absSeconds % 3600) / 60
        return String(format: "%@%02d:%02d", sign, hours, minutes)
    }
}
