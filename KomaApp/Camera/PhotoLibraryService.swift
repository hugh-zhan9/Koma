import Foundation
import ImageIO
import KomaCore
import Photos
import Synchronization
import UniformTypeIdentifiers

enum PhotoLibraryServiceError: Error, LocalizedError, Sendable {
    case accessDenied
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .accessDenied: "请在设置中允许 Koma 添加照片。"
        case .encodingFailed: "无法编码照片。"
        }
    }
}

enum PhotoLibraryService {
    static func requestAuthorizationIfNeeded() async -> Bool {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        }
        return status == .authorized || status == .limited
    }

    static func saveEncodedPhotoData(
        _ data: Data,
        fileExtension: String = "HEIC",
        creationDate: Date? = nil
    ) async throws -> String? {
        try await save(data, fileExtension: fileExtension, rawData: nil, creationDate: creationDate)
    }

    static func saveImageData(
        _ data: Data,
        fileExtension: String = "HEIC",
        creationDate: Date? = nil
    ) async throws -> String? {
        try await saveEncodedPhotoData(data, fileExtension: fileExtension, creationDate: creationDate)
    }

    static func saveCGImage(
        _ cgImage: CGImage,
        metadata: PhotoMetadata? = nil,
        recipeName: String? = nil,
        format: ExportFormat = .heic,
        quality: CGFloat = 0.95
    ) async throws -> String? {
        if let metadata {
            guard let encoded = ImageExporter.encodeImage(
                cgImage,
                metadata: metadata,
                recipeName: recipeName,
                format: format,
                quality: quality
            ) else {
                throw PhotoLibraryServiceError.encodingFailed
            }
            let actualExtension = ImageExporter.fileExtension(for: encoded, fallback: format)
            return try await saveEncodedPhotoData(
                encoded,
                fileExtension: actualExtension,
                creationDate: metadata.capturedAt
            )
        }

        let (encoded, actualExtension) = try encodePlainImage(cgImage, format: format, quality: quality)
        return try await saveEncodedPhotoData(encoded, fileExtension: actualExtension, creationDate: nil)
    }

    static func saveRawPlusProcessed(
        rawData: Data,
        processedJPEGData: Data,
        creationDate: Date? = nil
    ) async throws -> String? {
        try await save(processedJPEGData, fileExtension: "JPG", rawData: rawData, creationDate: creationDate)
    }

    static func saveRawPlusProcessed(
        rawData: Data,
        processedCGImage: CGImage,
        metadata: PhotoMetadata? = nil,
        recipeName: String? = nil,
        quality: CGFloat = 0.94
    ) async throws -> String? {
        let processedData: Data
        let processedExtension: String
        if let metadata {
            guard let encoded = ImageExporter.encodeImage(
                processedCGImage,
                metadata: metadata,
                recipeName: recipeName,
                format: .jpeg,
                quality: quality
            ) else {
                throw PhotoLibraryServiceError.encodingFailed
            }
            processedData = encoded
            processedExtension = ImageExporter.fileExtension(for: encoded, fallback: .jpeg)
        } else {
            let (encoded, ext) = try encodePlainImage(processedCGImage, format: .jpeg, quality: quality)
            processedData = encoded
            processedExtension = ext
        }

        return try await save(
            processedData,
            fileExtension: processedExtension,
            rawData: rawData,
            creationDate: metadata?.capturedAt
        )
    }

    private static func encodePlainImage(
        _ cgImage: CGImage,
        format: ExportFormat,
        quality: CGFloat
    ) throws -> (Data, String) {
        let clampedQuality = min(1, max(0, quality))
        let candidates: [(UTType, String)] = format == .heic
            ? [(.heic, "HEIC"), (.jpeg, "JPG")]
            : [(.jpeg, "JPG")]

        for (utType, ext) in candidates {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                data, utType.identifier as CFString, 1, nil
            ) else { continue }
            let options = [kCGImageDestinationLossyCompressionQuality: clampedQuality]
            CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
            if CGImageDestinationFinalize(destination) {
                return (data as Data, ext)
            }
        }
        throw PhotoLibraryServiceError.encodingFailed
    }

    private static func uniformTypeIdentifier(for normalizedExtension: String) -> String? {
        switch normalizedExtension {
        case "HEIC", "HEIF":
            return UTType.heic.identifier
        case "JPG", "JPEG":
            return UTType.jpeg.identifier
        case "DNG":
            return "com.adobe.raw-image"
        case "PNG":
            return UTType.png.identifier
        default:
            return UTType(filenameExtension: normalizedExtension.lowercased())?.identifier
        }
    }

    private static func save(
        _ data: Data,
        fileExtension: String,
        rawData: Data?,
        creationDate: Date?
    ) async throws -> String? {
        guard await requestAuthorizationIfNeeded() else { throw PhotoLibraryServiceError.accessDenied }
        let cleanExtension = fileExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            .uppercased()
        let resolvedExtension = cleanExtension.isEmpty ? "HEIC" : cleanExtension
        let uti = uniformTypeIdentifier(for: resolvedExtension)

        let identifier = Mutex<String?>(nil)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let creationDate {
                request.creationDate = creationDate
            }
            let name = "KOMA_\(UUID().uuidString)"
            let photo = PHAssetResourceCreationOptions()
            photo.originalFilename = "\(name).\(resolvedExtension)"
            if let uti {
                photo.uniformTypeIdentifier = uti
            }
            request.addResource(with: .photo, data: data, options: photo)

            if let rawData {
                let raw = PHAssetResourceCreationOptions()
                raw.originalFilename = "\(name).DNG"
                raw.uniformTypeIdentifier = "com.adobe.raw-image"
                request.addResource(with: .alternatePhoto, data: rawData, options: raw)
            }
            identifier.withLock { $0 = request.placeholderForCreatedAsset?.localIdentifier }
        }
        return identifier.withLock { $0 }
    }
}
