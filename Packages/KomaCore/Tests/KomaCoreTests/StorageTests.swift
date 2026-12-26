import CoreImage
import Foundation
import ImageIO
import KomaCore
import Testing
import UniformTypeIdentifiers

func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

struct RecipeStoreTests {
    @Test func catalogAndCustomEdits() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RecipeStore(baseDirectory: directory)
        let catalog = FilmRecipe.builtInCatalog
        #expect(store.loadAll() == catalog)
        let initialFavorite = try #require(catalog.first { $0.isFavorite })
        let toggled = try store.toggleFavorite(id: initialFavorite.id)
        #expect(toggled.first { $0.id == initialFavorite.id }?.isFavorite == false)
        var custom = FilmRecipe(slug: "test", name: "First", shortCode: "T1", filmBase: "Color Negative",
                                canister: catalog[0].canister, parameters: .neutral)
        try store.saveCustomRecipe(custom)
        _ = try store.toggleFavorite(id: custom.id)
        custom.name = "Edited"
        try store.saveCustomRecipe(custom)
        let reopened = RecipeStore(baseDirectory: directory)
        let loaded = reopened.loadAll()
        #expect(loaded.count == catalog.count + 1)
        #expect(loaded.first { $0.id == initialFavorite.id }?.isFavorite == false)
        custom.isFavorite = true
        #expect(loaded.last == custom)
        try reopened.deleteCustomRecipe(id: custom.id)
        #expect(store.loadAll() == toggled)
        #expect(throws: CocoaError.self) { try reopened.saveCustomRecipe(catalog[0]) }
        #expect(throws: CocoaError.self) { try reopened.deleteCustomRecipe(id: catalog[0].id) }
    }

    @Test func validatedImports() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RecipeStore(baseDirectory: directory)
        let source = directory.appending(path: "identity.cube")
        try identityCube.write(to: source, atomically: true, encoding: .utf8)
        let name = try store.importLUT(from: source)
        let second = try store.importLUT(from: source)
        #expect(name != second && name.hasSuffix(".cube"))
        #expect(try String(contentsOf: store.lutURL(for: name), encoding: .utf8) == identityCube)
        try "LUT_3D_SIZE 1".write(to: source, atomically: true, encoding: .utf8)
        #expect(throws: CubeLUTError.self) { try store.importLUT(from: source) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.lutDirectory.path).count == 2)
    }
}

struct RollStoreTests {
    @Test func captureAndReload() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RollStore(baseDirectory: directory)
        #expect(store.loadItems().isEmpty)
        let rect = CGRect(x: 0, y: 0, width: 960, height: 640)
        let preview = try #require(testContext.createCGImage(solid(.blue, in: rect), from: rect))
        let data = try jpeg(preview, properties: [kCGImagePropertyOrientation: 6])
        let filename = store.nextFilename(format: .heif)
        #expect(filename == "KOMA_0001.HEIC")
        let recipe = FilmRecipe.builtInCatalog[2]
        var item = try store.saveCapture(
            originalData: data, previewCGImage: preview, metadata: PhotoMetadata(filename: filename),
            recipe: recipe, photosAssetIdentifier: "photos-id"
        )
        #expect(item.recipeID == recipe.id && item.recipeShortCode == recipe.shortCode)
        #expect(item.photosAssetIdentifier == "photos-id")
        let originalURL = store.originalURL(for: item)
        let thumbnailURL = store.thumbnailURL(for: item)
        #expect(try Data(contentsOf: originalURL) == data)
        let oriented = try #require(store.loadOriginalCIImage(for: item))
        #expect(oriented.extent.size == CGSize(width: 640, height: 960))
        let source = try #require(CGImageSourceCreateWithURL(thumbnailURL as CFURL, nil))
        #expect(CGImageSourceGetType(source) == UTType.jpeg.identifier as CFString)
        let thumbnail = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(thumbnail.width == 600 && thumbnail.height == 400)

        let reopened = RollStore(baseDirectory: directory)
        #expect(reopened.loadItems() == [item])
        let next = reopened.nextFilename(format: .proRAW)
        #expect(next == "KOMA_0002.DNG")
        #expect(reopened.nextFilename(format: .raw) == "KOMA_0003.DNG")
        let earlier = PhotoMetadata(filename: next, capturedAt: item.metadata.capturedAt.addingTimeInterval(-20),
                                    format: .proRAW)
        let other = try reopened.saveCapture(originalData: data, previewCGImage: preview, metadata: earlier,
                                             recipe: nil, photosAssetIdentifier: nil)
        item.isFavorite = true
        item.adjustments.exposureDelta = 0.2
        item.frameOptions.style = .polaroid
        try reopened.updateItem(item)
        #expect(store.loadItems() == [item, other])
        try store.deleteItem(id: item.id)
        #expect(!FileManager.default.fileExists(atPath: originalURL.path))
        #expect(!FileManager.default.fileExists(atPath: thumbnailURL.path))
        #expect(reopened.loadItems() == [other])
        try reopened.deleteItem(id: other.id)
        #expect(store.loadItems().isEmpty)
    }

    @Test func regenerateThumbnailUpdatesDiskAndPreservesOriginal() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RollStore(baseDirectory: directory)

        let rect = CGRect(x: 0, y: 0, width: 800, height: 600)
        let bluePreview = try #require(testContext.createCGImage(solid(.blue, in: rect), from: rect))
        let originalData = try jpeg(bluePreview)

        let item = try store.saveCapture(
            originalData: originalData,
            previewCGImage: bluePreview,
            metadata: PhotoMetadata(filename: store.nextFilename(format: .heif)),
            recipe: FilmRecipe.builtInCatalog[0],
            photosAssetIdentifier: nil
        )

        func centerRGB(at url: URL) throws -> (UInt8, UInt8, UInt8, Int, Int) {
            let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let cg = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
            let bytes = pixels(CIImage(cgImage: cg))
            let idx = ((cg.height / 2) * cg.width + (cg.width / 2)) * 4
            return (bytes[idx], bytes[idx + 1], bytes[idx + 2], cg.width, cg.height)
        }

        let thumbURL = store.thumbnailURL(for: item)
        let before = try centerRGB(at: thumbURL)
        #expect(before.2 > 200 && before.0 < 40)
        #expect(before.3 == 600 && before.4 == 450)

        // Simulate Darkroom re-grade (portrait frame output with warm red tone) and refresh thumbnail.
        let editedRect = CGRect(x: 0, y: 0, width: 900, height: 1200)
        let redPreview = try #require(testContext.createCGImage(solid(.red, in: editedRect), from: editedRect))
        try store.regenerateThumbnail(for: item, previewCGImage: redPreview)

        let after = try centerRGB(at: thumbURL)
        #expect(after.0 > 200 && after.2 < 40)
        #expect(after.3 == 450 && after.4 == 600)

        // Original file on disk must remain strictly non-destructive (byte-for-byte identical).
        #expect(try Data(contentsOf: store.originalURL(for: item)) == originalData)

        // Deleting item and attempting thumbnail regeneration must throw.
        try store.deleteItem(id: item.id)
        #expect(throws: CocoaError.self) {
            try store.regenerateThumbnail(for: item, previewCGImage: redPreview)
        }
    }
}
