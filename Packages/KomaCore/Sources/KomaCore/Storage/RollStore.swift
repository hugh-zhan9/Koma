import CoreImage
import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers

public final class RollStore: @unchecked Sendable {
    public let baseDirectory: URL
    private let lock = NSLock()
    private var lastNumber = 0
    private var indexURL: URL { baseDirectory.appending(path: "index.json") }

    public init(baseDirectory: URL? = nil) {
        self.baseDirectory = baseDirectory ?? URL.applicationSupportDirectory.appending(path: "Koma/Roll")
    }

    public func loadItems() -> [RollItem] {
        lock.withLock {
            do {
                return try readIndex().sorted { $0.metadata.capturedAt > $1.metadata.capturedAt }
            } catch {
                Logger().error("Cannot load roll: \(error)")
                return []
            }
        }
    }

    public func saveCapture(
        originalData: Data, previewCGImage: CGImage, metadata: PhotoMetadata,
        recipe: FilmRecipe?, photosAssetIdentifier: String?
    ) throws -> RollItem {
        let id = UUID()
        let item = RollItem(
            id: id, metadata: metadata, recipeID: recipe?.id,
            recipeShortCode: recipe?.shortCode ?? "RAW", recipeName: recipe?.name ?? "Original",
            originalFileName: "\(id).\(metadata.format.fileExtension)",
            thumbnailFileName: "\(id).jpg", photosAssetIdentifier: photosAssetIdentifier
        )
        let thumbnail = try Self.thumbnail(previewCGImage)
        try lock.withLock {
            var items = try readIndex()
            items.append(item)
            try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
            let originalURL = originalURL(for: item)
            let thumbnailURL = thumbnailURL(for: item)
            try originalData.write(to: originalURL, options: .atomic)
            do {
                try thumbnail.write(to: thumbnailURL, options: .atomic)
                try writeIndex(items)
            } catch {
                try? FileManager.default.removeItem(at: originalURL)
                try? FileManager.default.removeItem(at: thumbnailURL)
                throw error
            }
        }
        return item
    }

    public func updateItem(_ item: RollItem) throws {
        try lock.withLock {
            var items = try readIndex()
            guard let index = items.firstIndex(where: { $0.id == item.id }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            guard items[index].originalFileName == item.originalFileName,
                  items[index].thumbnailFileName == item.thumbnailFileName else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            items[index] = item
            try writeIndex(items)
        }
    }

    public func deleteItem(id: UUID) throws {
        try lock.withLock {
            var items = try readIndex()
            guard let index = items.firstIndex(where: { $0.id == id }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let item = items.remove(at: index)
            try writeIndex(items)
            try FileManager.default.removeItem(at: originalURL(for: item))
            try FileManager.default.removeItem(at: thumbnailURL(for: item))
        }
    }

    public func originalURL(for item: RollItem) -> URL {
        baseDirectory.appendingPathComponent(item.originalFileName)
    }

    public func thumbnailURL(for item: RollItem) -> URL {
        baseDirectory.appendingPathComponent(item.thumbnailFileName)
    }

    public func loadOriginalCIImage(for item: RollItem) -> CIImage? {
        FilmPipeline.loadCIImage(from: originalURL(for: item))
    }

    public func regenerateThumbnail(for item: RollItem, previewCGImage: CGImage) throws {
        let thumbnail = try Self.thumbnail(previewCGImage)
        try lock.withLock {
            let items = try readIndex()
            guard let stored = items.first(where: { $0.id == item.id }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            guard stored.thumbnailFileName == item.thumbnailFileName else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
            try thumbnail.write(to: thumbnailURL(for: stored), options: .atomic)
        }
    }

    public func nextFilename(format: CaptureFormat) -> String {
        lock.withLock {
            if lastNumber == 0 {
                do {
                    for item in try readIndex() {
                        let name = item.metadata.filename
                        if name.hasPrefix("KOMA_"), let digits = name.dropFirst(5).split(separator: ".").first,
                           let number = Int(digits) {
                            lastNumber = max(lastNumber, number)
                        }
                    }
                } catch {
                    Logger().error("Cannot read roll sequence: \(error)")
                }
            }
            lastNumber += 1
            return String(format: "KOMA_%04ld.", lastNumber) + format.fileExtension
        }
    }

    private func readIndex() throws -> [RollItem] {
        do {
            return try JSONDecoder().decode([RollItem].self, from: Data(contentsOf: indexURL))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    private func writeIndex(_ items: [RollItem]) throws {
        try JSONEncoder().encode(items).write(to: indexURL, options: .atomic)
    }

    private static func thumbnail(_ image: CGImage) throws -> Data {
        let scale = min(1, 600 / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let preview = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, preview, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
