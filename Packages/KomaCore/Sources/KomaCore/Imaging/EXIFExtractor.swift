import Foundation
import ImageIO

public enum EXIFExtractor {
    public static func extractMetadata(
        from imageData: Data,
        filename: String,
        format: CaptureFormat,
        aspectRatio: AspectRatio,
        fallbackFocalLength35mm: Int = 24,
        fallbackAperture: Double = 1.78,
        fallbackShutterSeconds: Double = 1.0 / 125.0,
        fallbackISO: Int = 100,
        fallbackEVBias: Double = 0.0,
        fallbackLensName: String = "24mm f/1.8",
        fallbackDeviceModel: String = "iPhone"
    ) -> PhotoMetadata {
        let source = CGImageSourceCreateWithData(imageData as CFData, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        var width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        var height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        if let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
           (5...8).contains(orientation) {
            swap(&width, &height)
        }

        let capturedAt = parseEXIFDate(
            dateString: exif?[kCGImagePropertyExifDateTimeOriginal] as? String
                ?? exif?[kCGImagePropertyExifDateTimeDigitized] as? String
                ?? tiff?[kCGImagePropertyTIFFDateTime] as? String,
            offsetString: exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String
                ?? exif?[kCGImagePropertyExifOffsetTimeDigitized] as? String
        )

        let isoValues = exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber]
        return PhotoMetadata(
            filename: filename,
            capturedAt: capturedAt ?? Date(),
            focalLength35mm: (exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.intValue ?? fallbackFocalLength35mm,
            aperture: (exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue ?? fallbackAperture,
            shutterSeconds: (exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue ?? fallbackShutterSeconds,
            iso: isoValues?.first?.intValue ?? fallbackISO,
            evBias: (exif?[kCGImagePropertyExifExposureBiasValue] as? NSNumber)?.doubleValue ?? fallbackEVBias,
            fileSizeBytes: Int64(imageData.count),
            pixelWidth: width,
            pixelHeight: height,
            format: format,
            aspectRatio: aspectRatio,
            lensName: exif?[kCGImagePropertyExifLensModel] as? String ?? fallbackLensName,
            deviceModel: tiff?[kCGImagePropertyTIFFModel] as? String ?? fallbackDeviceModel
        )
    }

    private static func parseEXIFDate(dateString: String?, offsetString: String?) -> Date? {
        guard let dateString, !dateString.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = parseTimezoneOffset(offsetString) ?? TimeZone.current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: dateString)
    }

    private static func parseTimezoneOffset(_ value: String?) -> TimeZone? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              value.count == 6,
              let signChar = value.first,
              signChar == "+" || signChar == "-" else {
            return nil
        }
        let body = value.dropFirst()
        let parts = body.split(separator: ":")
        guard parts.count == 2,
              let hours = Int(parts[0]),
              let minutes = Int(parts[1]),
              (0...23).contains(hours),
              (0...59).contains(minutes) else {
            return nil
        }
        let totalSeconds = (hours * 3600 + minutes * 60) * (signChar == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: totalSeconds)
    }
}
