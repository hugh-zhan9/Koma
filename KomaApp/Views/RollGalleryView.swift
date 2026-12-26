import SwiftUI
import PhotosUI
import KomaCore

struct RollGalleryView: View {
    @Bindable var appState: AppState
    @Binding var isTabBarHidden: Bool

    @State private var selectedFilter: RollFilter = .all
    @State private var selectedItemID: UUID?
    @State private var importedPickerItem: PhotosPickerItem?

    // Batch selection state
    @State private var isSelectionMode: Bool = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var isBatchExporting: Bool = false
    @State private var isBatchDeleteConfirmPresented: Bool = false

    private enum RollFilter: Hashable {
        case all
        case favorites
        case raw
        case recipe(id: UUID?, name: String, shortCode: String)
    }

    private struct RecipeChip: Hashable, Identifiable {
        let recipeID: UUID?
        let name: String
        let shortCode: String

        var id: String { "\(recipeID?.uuidString ?? "orig")-\(shortCode)" }
    }

    private var availableRecipeChips: [RecipeChip] {
        var seen: Set<String> = []
        var chips: [RecipeChip] = []
        for item in appState.rollItems {
            let chip = RecipeChip(
                recipeID: item.recipeID,
                name: item.recipeName,
                shortCode: item.recipeShortCode
            )
            if seen.insert(chip.id).inserted {
                chips.append(chip)
            }
        }
        return chips
    }

    private var filteredItems: [RollItem] {
        appState.rollItems.filter { item in
            switch selectedFilter {
            case .all:
                return true
            case .favorites:
                return item.isFavorite
            case .raw:
                return item.metadata.format.isRaw
            case let .recipe(id, _, shortCode):
                if let id {
                    return item.recipeID == id
                }
                return item.recipeID == nil && item.recipeShortCode == shortCode
            }
        }
    }

    private var selectedItems: [RollItem] {
        appState.rollItems.filter { selectedIDs.contains($0.id) }
    }

    private var areAllSelectedFavorited: Bool {
        !selectedItems.isEmpty && selectedItems.allSatisfy(\.isFavorite)
    }

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        let palette = appState.palette

        ZStack(alignment: .bottom) {
            if let activeID = selectedItemID,
               let index = filteredItems.firstIndex(where: { $0.id == activeID }) {
                PhotoDetailView(
                    appState: appState,
                    items: filteredItems,
                    currentIndex: index,
                    onSelectID: { newID in
                        selectedItemID = newID
                    },
                    onDismiss: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            selectedItemID = nil
                            isTabBarHidden = isSelectionMode
                        }
                    }
                )
                .transition(.opacity)
            } else {
                galleryGridContent(palette: palette)
                    .transition(.opacity)

                if isSelectionMode {
                    batchActionBar(palette: palette)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isSelectionMode)
        .onChange(of: importedPickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    appState.importPhotoData(data)
                }
                importedPickerItem = nil
            }
        }
        .onChange(of: appState.rollItems) { _, newItems in
            let validIDs = Set(newItems.map(\.id))
            selectedIDs.formIntersection(validIDs)
            if newItems.isEmpty && isSelectionMode {
                exitSelectionMode()
            }
            if case .recipe = selectedFilter, filteredItems.isEmpty {
                selectedFilter = .all
            }
            if let activeID = selectedItemID, !filteredItems.contains(where: { $0.id == activeID }) {
                selectedItemID = nil
                isTabBarHidden = isSelectionMode
            }
        }
        .confirmationDialog(
            "确定要从暗房永久删除选中的 \(selectedIDs.count) 张照片吗？",
            isPresented: $isBatchDeleteConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("删除 \(selectedIDs.count) 张照片", role: .destructive) {
                let idsToDelete = selectedIDs
                appState.batchDeleteRollItems(ids: idsToDelete)
                exitSelectionMode()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func galleryGridContent(palette: KomaPalette) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        KomaWordmark(palette: palette, size: 28)
                        KomaStatusDotLabel(
                            text: isSelectionMode
                                ? "SELECT MODE · \(selectedIDs.count) SELECTED"
                                : "DARKROOM · \(appState.rollItems.count) FRAMES",
                            palette: palette,
                            dotColor: isSelectionMode ? palette.amberAccent : palette.inkPrimary
                        )
                    }

                    Spacer()

                    HStack(spacing: 8) {
                        if !appState.rollItems.isEmpty {
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                if isSelectionMode {
                                    exitSelectionMode()
                                } else {
                                    enterSelectionMode()
                                }
                            } label: {
                                Text(isSelectionMode ? "DONE" : "SELECT")
                                    .font(KomaFont.mono(11, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(isSelectionMode ? palette.primaryPillText : palette.inkPrimary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(
                                        Capsule()
                                            .fill(isSelectionMode ? palette.primaryPillFill : palette.surface)
                                            .shadow(color: palette.shadow, radius: 6, x: 0, y: 2)
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(isSelectionMode ? Color.clear : palette.hairline, lineWidth: 0.8)
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        if !isSelectionMode {
                            PhotosPicker(selection: $importedPickerItem, matching: .images) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(palette.inkPrimary)
                                    .frame(width: 38, height: 38)
                                    .background(
                                        Circle()
                                            .fill(palette.surface)
                                            .shadow(color: palette.shadow, radius: 8, x: 0, y: 3)
                                    )
                                    .overlay(
                                        Circle()
                                            .strokeBorder(palette.hairline, lineWidth: 0.8)
                                    )
                            }
                            .accessibilityLabel("从系统相册导入照片调色")

                            KomaThemeToggleButton(appearance: $appState.appearance, palette: palette)
                                .frame(width: 38, height: 38)
                                .background(
                                    Circle()
                                        .fill(palette.surface)
                                        .shadow(color: palette.shadow, radius: 8, x: 0, y: 3)
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(palette.hairline, lineWidth: 0.8)
                                )
                        }
                    }
                }

                // Filter chips: All, ★, RAW + dynamic recipe chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(filter: .all, label: "All", isStar: false, palette: palette)
                        filterChip(filter: .favorites, label: "★", isStar: true, palette: palette)
                        filterChip(filter: .raw, label: "RAW", isStar: false, palette: palette)

                        if !availableRecipeChips.isEmpty {
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(width: 1, height: 18)
                                .padding(.horizontal, 2)

                            ForEach(availableRecipeChips) { chip in
                                let targetFilter = RollFilter.recipe(
                                    id: chip.recipeID,
                                    name: chip.name,
                                    shortCode: chip.shortCode
                                )
                                let isSelected = selectedFilter == targetFilter
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    selectedFilter = targetFilter
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(chip.shortCode)
                                            .font(KomaFont.mono(10.5, weight: .bold))
                                            .foregroundStyle(isSelected ? palette.amberAccent : palette.inkTertiary)
                                        Text(chip.name)
                                            .font(KomaFont.mono(11.5, weight: isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? palette.primaryPillText : palette.inkSecondary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(isSelected ? palette.primaryPillFill : palette.surface))
                                    .overlay(Capsule().strokeBorder(isSelected ? Color.clear : palette.hairline, lineWidth: 0.8))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                if isSelectionMode && !filteredItems.isEmpty {
                    HStack {
                        let visibleIDs = Set(filteredItems.map(\.id))
                        let allVisibleSelected = !visibleIDs.isEmpty && visibleIDs.isSubset(of: selectedIDs)
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            if allVisibleSelected {
                                selectedIDs.subtract(visibleIDs)
                            } else {
                                selectedIDs.formUnion(visibleIDs)
                            }
                        } label: {
                            Text(allVisibleSelected ? "取消全选当前列表" : "全选当前列表 (\(filteredItems.count))")
                                .font(KomaFont.mono(11, weight: .semibold))
                                .foregroundStyle(palette.amberAccent)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if !selectedIDs.isEmpty {
                            Button("清空选择") {
                                selectedIDs.removeAll()
                            }
                            .font(KomaFont.mono(11, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                        }
                    }
                    .padding(.horizontal, 2)
                }

                if filteredItems.isEmpty {
                    emptyRollView(palette: palette)
                } else {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(filteredItems) { item in
                            rollThumbnailTile(item: item, palette: palette)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 114)
        }
        .background(palette.canvas)
    }

    private func filterChip(filter: RollFilter, label: String, isStar: Bool, palette: KomaPalette) -> some View {
        let isSelected = selectedFilter == filter
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            selectedFilter = filter
        } label: {
            Group {
                if isStar {
                    Image(systemName: "star.fill")
                        .font(.system(size: 11))
                } else {
                    Text(label)
                        .font(KomaFont.mono(12, weight: isSelected ? .semibold : .regular))
                }
            }
            .foregroundStyle(isSelected ? palette.primaryPillText : palette.inkSecondary)
            .padding(.horizontal, isStar ? 13 : 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(isSelected ? palette.primaryPillFill : palette.surface))
            .overlay(Capsule().strokeBorder(isSelected ? Color.clear : palette.hairline, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func rollThumbnailTile(item: RollItem, palette: KomaPalette) -> some View {
        let isChecked = selectedIDs.contains(item.id)

        return Button {
            if isSelectionMode {
                UISelectionFeedbackGenerator().selectionChanged()
                if isChecked {
                    selectedIDs.remove(item.id)
                } else {
                    selectedIDs.insert(item.id)
                }
            } else {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    selectedItemID = item.id
                    isTabBarHidden = true
                }
            }
        } label: {
            GeometryReader { geo in
                ZStack(alignment: .bottomLeading) {
                    ThumbnailImageView(
                        url: appState.rollStore.thumbnailURL(for: item),
                        revision: appState.thumbnailRevision(for: item.id),
                        maxPixelSize: 480,
                        contentMode: .fill,
                        placeholderColor: palette.surfaceMuted
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                    // Subtle bottom scrim + recipe/RAW micro badges
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.45)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    HStack(spacing: 4) {
                        Text(item.recipeShortCode)
                            .font(KomaFont.mono(9, weight: .bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.55)))

                        if item.metadata.format.isRaw {
                            Text("RAW")
                                .font(KomaFont.mono(8.5, weight: .bold))
                                .foregroundStyle(Color(hex: "#DFA93C"))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.black.opacity(0.6)))
                        }

                        Spacer()

                        if item.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Color(hex: "#DFA93C"))
                        }
                    }
                    .padding(6)

                    // Selection badge overlay
                    if isSelectionMode {
                        Color.black.opacity(isChecked ? 0.16 : 0.04)

                        VStack {
                            HStack {
                                Spacer()
                                ZStack {
                                    Circle()
                                        .fill(isChecked ? palette.amberAccent : Color.black.opacity(0.42))
                                        .frame(width: 22, height: 22)
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.2)
                                        .frame(width: 22, height: 22)
                                    if isChecked {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(Color.black)
                                    }
                                }
                                .padding(6)
                            }
                            Spacer()
                        }
                    }
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelectionMode && isChecked ? palette.amberAccent : palette.hairline,
                        lineWidth: isSelectionMode && isChecked ? 2.0 : 0.8
                    )
            )
            .scaleEffect(isSelectionMode && isChecked ? 0.97 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isChecked)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Batch Action Bar

    private func batchActionBar(palette: KomaPalette) -> some View {
        let hasSelection = !selectedIDs.isEmpty

        return HStack(spacing: 10) {
            Text("\(selectedIDs.count) 项")
                .font(KomaFont.mono(11.5, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .padding(.leading, 8)

            Spacer()

            // Batch Export to Photos
            Button {
                guard hasSelection, !isBatchExporting else { return }
                let ids = selectedIDs
                isBatchExporting = true
                Task {
                    let result = await appState.batchExportToPhotos(ids: ids)
                    isBatchExporting = false
                    if result.failed == 0 {
                        appState.showToast("已导出 \(result.succeeded) 张至系统相册")
                        exitSelectionMode()
                    } else {
                        appState.showToast("导出完成：成功 \(result.succeeded)，失败 \(result.failed)")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if isBatchExporting {
                        ProgressView()
                            .tint(palette.primaryPillText)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(isBatchExporting ? "导出中" : "导出相册")
                        .font(KomaFont.mono(11, weight: .semibold))
                }
                .foregroundStyle(palette.primaryPillText)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Capsule().fill(hasSelection ? palette.primaryPillFill : palette.inkTertiary.opacity(0.4)))
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection || isBatchExporting)

            // Batch Favorite toggle
            Button {
                guard hasSelection else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                appState.batchSetFavorite(ids: selectedIDs, isFavorite: !areAllSelectedFavorited)
            } label: {
                Image(systemName: areAllSelectedFavorited ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(hasSelection ? palette.amberAccent : palette.inkTertiary)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(palette.surfaceMuted))
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection || isBatchExporting)
            .accessibilityLabel(areAllSelectedFavorited ? "取消收藏所选" : "收藏所选")

            // Batch Delete
            Button {
                guard hasSelection else { return }
                isBatchDeleteConfirmPresented = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(hasSelection ? palette.terracottaActiveInk : palette.inkTertiary)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(palette.surfaceMuted))
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection || isBatchExporting)
            .accessibilityLabel("删除所选照片")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(palette.floatingBarBackground)
                .shadow(color: palette.shadow, radius: 18, x: 0, y: 6)
        )
        .overlay(
            Capsule()
                .strokeBorder(palette.hairline, lineWidth: 0.8)
        )
    }

    private func enterSelectionMode() {
        isSelectionMode = true
        selectedIDs.removeAll()
        isTabBarHidden = true
    }

    private func exitSelectionMode() {
        isSelectionMode = false
        selectedIDs.removeAll()
        isTabBarHidden = (selectedItemID != nil)
    }

    /// Minimalist line-art empty darkroom state inspired by IMG_9370.JPG.
    private func emptyRollView(palette: KomaPalette) -> some View {
        VStack(spacing: 22) {
            Spacer().frame(height: 36)

            // Minimalist 35mm film strip line drawing
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(palette.inkPrimary, lineWidth: 1.3)
                    .frame(width: 72, height: 108)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(palette.inkSecondary.opacity(0.6), lineWidth: 1.0)
                    .frame(width: 44, height: 64)
                VStack(spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in
                        HStack {
                            RoundedRectangle(cornerRadius: 1).strokeBorder(palette.inkPrimary, lineWidth: 0.9).frame(width: 5, height: 7)
                            Spacer()
                            RoundedRectangle(cornerRadius: 1).strokeBorder(palette.inkPrimary, lineWidth: 0.9).frame(width: 5, height: 7)
                        }
                    }
                }
                .padding(.horizontal, 4)
                .frame(width: 72)
            }

            VStack(spacing: 10) {
                Text(selectedFilter == .all ? "DARKROOM · STANDBY" : "FILTER · NO FRAMES")
                    .font(KomaFont.mono(12, weight: .medium))
                    .tracking(2.2)
                    .foregroundStyle(palette.inkSecondary)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("01")
                            .font(KomaFont.mono(11.5))
                            .foregroundStyle(palette.inkTertiary)
                        Text("SHOOT")
                            .font(KomaFont.mono(12, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("/ NON-DESTRUCTIVE RAW & HEIF")
                            .font(KomaFont.mono(11))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    HStack(spacing: 10) {
                        Text("02")
                            .font(KomaFont.mono(11.5))
                            .foregroundStyle(palette.inkTertiary)
                        Text("IMPORT")
                            .font(KomaFont.mono(12, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("/ FILM GRADE & EXIF FRAME")
                            .font(KomaFont.mono(11))
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                .padding(.top, 4)
            }

            if selectedFilter == .all {
                Button {
                    appState.selectedTab = .shoot
                } label: {
                    Text("开始拍摄")
                        .font(KomaFont.sans(14, weight: .semibold))
                        .foregroundStyle(palette.primaryPillText)
                        .padding(.horizontal, 36)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(palette.primaryPillFill))
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            } else {
                Button {
                    selectedFilter = .all
                } label: {
                    Text("查看全部照片")
                        .font(KomaFont.sans(13.5, weight: .semibold))
                        .foregroundStyle(palette.primaryPillText)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 11)
                        .background(Capsule().fill(palette.primaryPillFill))
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
