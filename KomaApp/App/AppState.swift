import SwiftUI
import CoreImage
import ImageIO
import KomaCore

enum KomaTab: String, CaseIterable, Identifiable, Sendable {
    case shoot = "SHOOT"
    case style = "STYLE"
    case roll = "ROLL"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .shoot: return "camera.aperture"
        case .style: return "circle.grid.2x1.left.filled"
        case .roll: return "photo.stack"
        }
    }
}

@MainActor
@Observable
final class AppState {
    var appearance: KomaShellAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "koma.appearance")
        }
    }
    var selectedTab: KomaTab = .shoot
    var autoSaveToPhotos: Bool {
        didSet {
            UserDefaults.standard.set(autoSaveToPhotos, forKey: "koma.autoSaveToPhotos")
        }
    }
    var preserveExifOnExport: Bool {
        didSet {
            UserDefaults.standard.set(preserveExifOnExport, forKey: "koma.preserveExifOnExport")
        }
    }
    var showGrid: Bool {
        didSet {
            UserDefaults.standard.set(showGrid, forKey: "koma.showGrid")
        }
    }
    var showLevel: Bool {
        didSet {
            UserDefaults.standard.set(showLevel, forKey: "koma.showLevel")
        }
    }
    var showHistogram: Bool {
        didSet {
            UserDefaults.standard.set(showHistogram, forKey: "koma.showHistogram")
            cameraEngine.isHistogramEnabled = showHistogram
        }
    }
    var focusPeakingInMF: Bool {
        didSet {
            UserDefaults.standard.set(focusPeakingInMF, forKey: "koma.focusPeakingInMF")
            cameraEngine.autoFocusPeakingInMF = focusPeakingInMF
        }
    }
    var highlightZebraEnabled: Bool {
        didSet {
            UserDefaults.standard.set(highlightZebraEnabled, forKey: "koma.highlightZebraEnabled")
            cameraEngine.isHighlightZebraEnabled = highlightZebraEnabled
        }
    }

    var recipes: [FilmRecipe]
    var activeRecipeID: UUID
    var rollItems: [RollItem]
    var thumbnailRevisions: [UUID: Int] = [:]
    var toastMessage: String?

    let recipeStore: RecipeStore
    let rollStore: RollStore
    let filmPipeline: FilmPipeline
    let cameraEngine: CameraEngine
    let motionMonitor: MotionLevelMonitor

    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var thumbnailTasks: [UUID: Task<Void, Never>] = [:]

    var palette: KomaPalette {
        KomaPalette(appearance: appearance)
    }

    var activeRecipe: FilmRecipe {
        recipes.first(where: { $0.id == activeRecipeID }) ?? recipes.first ?? FilmRecipe.builtInCatalog[0]
    }

    init() {
        let defaults = UserDefaults.standard

        let savedAppearance = defaults.string(forKey: "koma.appearance")
            .flatMap(KomaShellAppearance.init(rawValue:)) ?? .galleryLight
        self.appearance = savedAppearance

        self.autoSaveToPhotos = defaults.object(forKey: "koma.autoSaveToPhotos") == nil
            ? true
            : defaults.bool(forKey: "koma.autoSaveToPhotos")

        self.preserveExifOnExport = defaults.object(forKey: "koma.preserveExifOnExport") == nil
            ? true
            : defaults.bool(forKey: "koma.preserveExifOnExport")

        self.showGrid = defaults.object(forKey: "koma.showGrid") == nil
            ? true
            : defaults.bool(forKey: "koma.showGrid")

        self.showLevel = defaults.object(forKey: "koma.showLevel") == nil
            ? true
            : defaults.bool(forKey: "koma.showLevel")

        self.showHistogram = defaults.object(forKey: "koma.showHistogram") == nil
            ? true
            : defaults.bool(forKey: "koma.showHistogram")

        self.focusPeakingInMF = defaults.object(forKey: "koma.focusPeakingInMF") == nil
            ? true
            : defaults.bool(forKey: "koma.focusPeakingInMF")

        self.highlightZebraEnabled = defaults.object(forKey: "koma.highlightZebraEnabled") == nil
            ? false
            : defaults.bool(forKey: "koma.highlightZebraEnabled")

        let recipeStore = RecipeStore()
        let rollStore = RollStore()
        let loadedRecipes = recipeStore.loadAll()
        let initialRecipe = loadedRecipes.first ?? FilmRecipe.builtInCatalog[0]

        self.recipeStore = recipeStore
        self.rollStore = rollStore
        self.recipes = loadedRecipes
        self.activeRecipeID = initialRecipe.id
        self.rollItems = rollStore.loadItems()

        let pipeline = FilmPipeline(lutDirectory: recipeStore.lutDirectory)
        self.filmPipeline = pipeline

        let engine = CameraEngine(filmPipeline: pipeline, initialRecipe: initialRecipe)
        let monitor = MotionLevelMonitor()
        self.cameraEngine = engine
        self.motionMonitor = monitor

        engine.bindMotionMonitor(monitor)
        engine.isHistogramEnabled = showHistogram
        engine.autoFocusPeakingInMF = focusPeakingInMF
        engine.isHighlightZebraEnabled = highlightZebraEnabled
        engine.updateCameraControlRecipes(loadedRecipes)

        engine.onRecipeSelectedFromHardware = { [weak self] recipe in
            guard let self else { return }
            self.activeRecipeID = recipe.id
            self.showToast("\(recipe.name) · \(recipe.shortCode)")
        }

        engine.onPhotoCaptured = { [weak self] payload in
            guard let self else { return }
            self.handleCapturedPhoto(payload)
        }
    }

    func thumbnailRevision(for id: UUID) -> Int {
        thumbnailRevisions[id] ?? 0
    }

    func recipe(for id: UUID?) -> FilmRecipe? {
        guard let id else { return nil }
        return recipes.first(where: { $0.id == id })
    }

    func selectRecipe(_ recipe: FilmRecipe) {
        activeRecipeID = recipe.id
        cameraEngine.setRecipe(recipe)
    }

    func toggleFavoriteRecipe(id: UUID) {
        do {
            recipes = try recipeStore.toggleFavorite(id: id)
            cameraEngine.updateCameraControlRecipes(recipes)
        } catch {
            showToast("收藏保存失败：\(error.localizedDescription)")
        }
    }

    func saveCustomRecipe(_ recipe: FilmRecipe) {
        do {
            try recipeStore.saveCustomRecipe(recipe)
            recipes = recipeStore.loadAll()
            filmPipeline.clearLUTCache()
            selectRecipe(recipe)
            cameraEngine.updateCameraControlRecipes(recipes)
            showToast("已保存配方「\(recipe.name)」")
        } catch {
            showToast("保存配方失败：\(error.localizedDescription)")
        }
    }

    func deleteCustomRecipe(id: UUID) {
        do {
            try recipeStore.deleteCustomRecipe(id: id)
            recipes = recipeStore.loadAll()
            if activeRecipeID == id, let fallback = recipes.first {
                selectRecipe(fallback)
            }
            cameraEngine.updateCameraControlRecipes(recipes)
            showToast("已删除自定义配方")
        } catch {
            showToast("删除失败：\(error.localizedDescription)")
        }
    }

    func importCubeLUT(from url: URL) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let fileName = try recipeStore.importLUT(from: url)
        filmPipeline.clearLUTCache()
        return fileName
    }

    func handleCapturedPhoto(_ payload: CapturedPhotoPayload) {
        var metadata = payload.metadata
        if metadata.filename.isEmpty {
            metadata.filename = rollStore.nextFilename(format: metadata.format)
        }

        do {
            let item = try rollStore.saveCapture(
                originalData: payload.originalData,
                previewCGImage: payload.displayCGImage,
                metadata: metadata,
                recipe: payload.recipe,
                photosAssetIdentifier: nil
            )
            rollItems.insert(item, at: 0)

            if autoSaveToPhotos {
                let saveFormat = metadata.format
                let originalData = payload.originalData
                let displayCGImage = payload.displayCGImage
                let capturedItemID = item.id
                let preserveExif = self.preserveExifOnExport
                let recipeName = payload.recipe?.name

                Task {
                    do {
                        let assetID: String?
                        if saveFormat.isRaw {
                            assetID = try await PhotoLibraryService.saveRawPlusProcessed(
                                rawData: originalData,
                                processedCGImage: displayCGImage,
                                metadata: preserveExif ? metadata : nil,
                                recipeName: recipeName,
                                quality: 0.94
                            )
                        } else {
                            assetID = try await PhotoLibraryService.saveCGImage(
                                displayCGImage,
                                metadata: preserveExif ? metadata : nil,
                                recipeName: recipeName,
                                format: .heic,
                                quality: 0.95
                            )
                        }

                        if let assetID, let idx = self.rollItems.firstIndex(where: { $0.id == capturedItemID }) {
                            var updated = self.rollItems[idx]
                            updated.photosAssetIdentifier = assetID
                            try? self.rollStore.updateItem(updated)
                            self.rollItems[idx] = updated
                        }
                    } catch {
                        self.showToast("已存暗房，写入系统相册失败")
                    }
                }
            }
        } catch {
            showToast("照片归档失败：\(error.localizedDescription)")
        }
    }

    func importPhotoData(_ data: Data) {
        let store = self.rollStore
        let pipeline = self.filmPipeline
        let currentRecipe = self.activeRecipe

        Task {
            let result: Result<RollItem, Error> = await Task.detached(priority: .userInitiated) {
                let isRaw = Self.isRawImageData(data)
                let captureFormat: CaptureFormat = isRaw ? .raw : .heif
                let filename = store.nextFilename(format: captureFormat)
                let metadata = EXIFExtractor.extractMetadata(
                    from: data,
                    filename: filename,
                    format: captureFormat,
                    aspectRatio: .fourThree
                )
                guard let ciImage = FilmPipeline.loadCIImage(from: data, isRAW: isRaw),
                      let rendered = pipeline.renderCGImage(
                        from: ciImage,
                        parameters: currentRecipe.parameters,
                        aspectRatio: nil
                      ) else {
                    return .failure(CocoaError(.fileReadCorruptFile))
                }
                do {
                    let item = try store.saveCapture(
                        originalData: data,
                        previewCGImage: rendered,
                        metadata: metadata,
                        recipe: currentRecipe,
                        photosAssetIdentifier: nil
                    )
                    return .success(item)
                } catch {
                    return .failure(error)
                }
            }.value

            switch result {
            case .success(let item):
                rollItems.insert(item, at: 0)
                showToast("已导入至暗房并应用 \(currentRecipe.name)")
            case .failure(let error):
                showToast("导入失败：\(error.localizedDescription)")
            }
        }
    }

    func updateRollItem(_ item: RollItem) {
        let previous = rollItems.first(where: { $0.id == item.id })
        do {
            try rollStore.updateItem(item)
            if let idx = rollItems.firstIndex(where: { $0.id == item.id }) {
                rollItems[idx] = item
            }

            let visualChanged = previous == nil ||
                previous?.recipeID != item.recipeID ||
                previous?.adjustments != item.adjustments ||
                previous?.frameOptions != item.frameOptions

            if visualChanged {
                scheduleThumbnailRegeneration(for: item)
            }
        } catch {
            showToast("更新失败：\(error.localizedDescription)")
        }
    }

    private func scheduleThumbnailRegeneration(for item: RollItem) {
        thumbnailTasks[item.id]?.cancel()

        let recipe = self.recipe(for: item.recipeID)
        let store = self.rollStore
        let pipeline = self.filmPipeline
        let itemID = item.id

        thumbnailTasks[itemID] = Task { [weak self] in
            // Coalesce rapid slider drags without delaying discrete recipe/frame taps noticeably.
            try? await Task.sleep(for: .milliseconds(85))
            guard !Task.isCancelled else { return }

            let rendered: CGImage? = await Task.detached(priority: .utility) {
                guard let preview = Self.renderItem(
                    item: item,
                    recipe: recipe,
                    rollStore: store,
                    pipeline: pipeline,
                    includeFrame: true,
                    showOriginalUnedited: false,
                    maxDimension: 600
                ) else { return nil }
                try? store.regenerateThumbnail(for: item, previewCGImage: preview)
                return preview
            }.value

            guard !Task.isCancelled, let self, let rendered else { return }
            let thumbURL = self.rollStore.thumbnailURL(for: item)
            let oldRev = self.thumbnailRevisions[itemID] ?? 0
            let newRev = oldRev + 1

            ThumbnailCache.shared.invalidate(url: thumbURL, revision: oldRev)
            let uiImage = UIImage(cgImage: rendered)
            for size in [200, 480, 600, 900] {
                let key = ThumbnailCache.cacheKey(url: thumbURL, revision: newRev, maxPixelSize: size)
                ThumbnailCache.shared.setImage(uiImage, forKey: key)
            }
            self.thumbnailRevisions[itemID] = newRev
            self.thumbnailTasks[itemID] = nil
        }
    }

    func deleteRollItem(id: UUID, showFeedback: Bool = true) {
        thumbnailTasks[id]?.cancel()
        thumbnailTasks[id] = nil
        if let existing = rollItems.first(where: { $0.id == id }) {
            ThumbnailCache.shared.invalidate(
                url: rollStore.thumbnailURL(for: existing),
                revision: thumbnailRevision(for: id)
            )
        }
        do {
            try rollStore.deleteItem(id: id)
            rollItems.removeAll(where: { $0.id == id })
            thumbnailRevisions[id] = nil
            if showFeedback {
                showToast("已从暗房移除")
            }
        } catch {
            if showFeedback {
                showToast("删除失败：\(error.localizedDescription)")
            }
        }
    }

    func batchSetFavorite(ids: Set<UUID>, isFavorite: Bool) {
        var changedCount = 0
        for id in ids {
            guard let idx = rollItems.firstIndex(where: { $0.id == id }) else { continue }
            var updated = rollItems[idx]
            if updated.isFavorite != isFavorite {
                updated.isFavorite = isFavorite
                try? rollStore.updateItem(updated)
                rollItems[idx] = updated
                changedCount += 1
            }
        }
        if changedCount > 0 {
            showToast(isFavorite ? "已收藏 \(changedCount) 张照片" : "已取消收藏 \(changedCount) 张照片")
        }
    }

    func batchDeleteRollItems(ids: Set<UUID>) {
        var deletedCount = 0
        for id in ids {
            thumbnailTasks[id]?.cancel()
            thumbnailTasks[id] = nil
            if let existing = rollItems.first(where: { $0.id == id }) {
                ThumbnailCache.shared.invalidate(
                    url: rollStore.thumbnailURL(for: existing),
                    revision: thumbnailRevision(for: id)
                )
            }
            if (try? rollStore.deleteItem(id: id)) != nil {
                rollItems.removeAll(where: { $0.id == id })
                thumbnailRevisions[id] = nil
                deletedCount += 1
            }
        }
        if deletedCount > 0 {
            showToast("已删除 \(deletedCount) 张照片")
        }
    }

    func batchExportToPhotos(ids: Set<UUID>) async -> (succeeded: Int, failed: Int) {
        let targets = rollItems.filter { ids.contains($0.id) }
        var succeeded = 0
        var failed = 0
        for target in targets {
            let ok = await exportToPhotos(item: target, showFeedback: false)
            if ok {
                succeeded += 1
            } else {
                failed += 1
            }
        }
        if succeeded > 0 {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        return (succeeded, failed)
    }

    /// Renders a photo non-destructively using its assigned recipe, per-photo adjustments, and optional frame.
    nonisolated static func renderItem(
        item: RollItem,
        recipe: FilmRecipe?,
        rollStore: RollStore,
        pipeline: FilmPipeline,
        includeFrame: Bool,
        showOriginalUnedited: Bool = false,
        maxDimension: CGFloat? = nil
    ) -> CGImage? {
        guard var ciImage = rollStore.loadOriginalCIImage(for: item) else { return nil }

        if let maxDimension, maxDimension > 0 {
            let maxSide = max(ciImage.extent.width, ciImage.extent.height)
            if maxSide > maxDimension {
                let scale = maxDimension / maxSide
                ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
        }

        let baseParams = showOriginalUnedited
            ? RecipeParameters.neutral
            : item.adjustments.applied(to: recipe?.parameters ?? .neutral)
        let cropRatio: AspectRatio? = item.metadata.aspectRatio == .fourThree ? nil : item.metadata.aspectRatio

        guard let graded = pipeline.renderCGImage(
            from: ciImage,
            parameters: baseParams,
            aspectRatio: cropRatio
        ) else { return nil }

        guard includeFrame else { return graded }

        return FrameRenderer.render(
            image: graded,
            metadata: item.metadata,
            recipeName: recipe?.name ?? item.recipeName,
            recipeShortCode: recipe?.shortCode ?? item.recipeShortCode,
            options: item.frameOptions
        )
    }

    /// Encodes a rendered full-resolution photo with optional EXIF metadata via `ImageExporter`.
    nonisolated private static func encodeRenderedForExport(
        item: RollItem,
        recipe: FilmRecipe?,
        rollStore: RollStore,
        pipeline: FilmPipeline,
        preserveExif: Bool,
        format: ExportFormat = .heic,
        quality: CGFloat = 0.96
    ) -> (data: Data, fileExtension: String)? {
        guard let rendered = Self.renderItem(
            item: item,
            recipe: recipe,
            rollStore: rollStore,
            pipeline: pipeline,
            includeFrame: true,
            showOriginalUnedited: false,
            maxDimension: nil
        ) else { return nil }

        if preserveExif {
            guard let data = ImageExporter.encodeImage(
                rendered,
                metadata: item.metadata,
                recipeName: recipe?.name ?? item.recipeName,
                format: format,
                quality: quality
            ) else { return nil }
            let ext = ImageExporter.fileExtension(for: data, fallback: format)
            return (data, ext)
        } else {
            if let data = Self.encodePlainImage(cgImage: rendered, format: format, quality: quality) {
                let ext = ImageExporter.fileExtension(for: data, fallback: format)
                return (data, ext)
            }
            return nil
        }
    }

    func exportToPhotos(item: RollItem, showFeedback: Bool = true) async -> Bool {
        let recipe = self.recipe(for: item.recipeID)
        let store = self.rollStore
        let pipeline = self.filmPipeline
        let preserveExif = self.preserveExifOnExport

        let encoded: (data: Data, fileExtension: String)? = await Task.detached(priority: .userInitiated) {
            Self.encodeRenderedForExport(
                item: item,
                recipe: recipe,
                rollStore: store,
                pipeline: pipeline,
                preserveExif: preserveExif,
                format: .heic,
                quality: 0.96
            )
        }.value

        guard let encoded else {
            if showFeedback { showToast("成片导出失败") }
            return false
        }

        do {
            let assetID = try await PhotoLibraryService.saveEncodedPhotoData(
                encoded.data,
                fileExtension: encoded.fileExtension,
                creationDate: preserveExif ? item.metadata.capturedAt : nil
            )
            if let assetID, let idx = self.rollItems.firstIndex(where: { $0.id == item.id }) {
                var updated = self.rollItems[idx]
                updated.photosAssetIdentifier = assetID
                try? self.rollStore.updateItem(updated)
                self.rollItems[idx] = updated
            }
            if showFeedback {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                showToast(preserveExif ? "已保存至系统相册（含完整 EXIF）" : "已保存到系统相册")
            }
            return true
        } catch {
            if showFeedback {
                showToast("相册权限或写入失败：\(error.localizedDescription)")
            }
            return false
        }
    }

    /// Renders & encodes an EXIF-preserved temporary file suitable for `UIActivityViewController` / AirDrop.
    func prepareShareFileURL(for item: RollItem) async -> URL? {
        let recipe = self.recipe(for: item.recipeID)
        let store = self.rollStore
        let pipeline = self.filmPipeline
        let preserveExif = self.preserveExifOnExport

        return await Task.detached(priority: .userInitiated) {
            guard let encoded = Self.encodeRenderedForExport(
                item: item,
                recipe: recipe,
                rollStore: store,
                pipeline: pipeline,
                preserveExif: preserveExif,
                format: .heic,
                quality: 0.95
            ) else { return nil }

            let stem = (item.metadata.filename as NSString).deletingPathExtension
            let cleanStem = stem.isEmpty ? "KOMA_\(UUID().uuidString.prefix(6))" : stem
            let fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(cleanStem).\(encoded.fileExtension)")
            try? FileManager.default.removeItem(at: fileURL)
            do {
                try encoded.data.write(to: fileURL, options: .atomic)
                return fileURL
            } catch {
                return nil
            }
        }.value
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                toastMessage = nil
            }
        }
    }

    nonisolated private static func isRawImageData(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else {
            return false
        }
        return type.lowercased().contains("raw") || type.lowercased().contains("dng")
    }

    nonisolated private static func encodePlainImage(cgImage: CGImage, format: ExportFormat, quality: CGFloat) -> Data? {
        let primaryUTI: CFString = (format == .heic ? "public.heic" : "public.jpeg") as CFString
        let data = NSMutableData()
        if let dest = CGImageDestinationCreateWithData(data, primaryUTI, 1, nil) {
            CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(dest) {
                return data as Data
            }
        }
        let fallback = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(fallback, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return fallback as Data
    }
}
