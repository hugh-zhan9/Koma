import CoreImage
import SwiftUI
import KomaCore

/// Editorial Photo Detail & Non-Destructive Darkroom Screen directly inspired by IMG_9368.JPG.
struct PhotoDetailView: View {
    @Bindable var appState: AppState
    let items: [RollItem]
    let currentIndex: Int
    let onSelectID: (UUID) -> Void
    let onDismiss: () -> Void

    @State private var renderedPreview: CGImage?
    @State private var darkroomHistogram: HistogramData = .empty
    @State private var showHistogram: Bool = false
    @State private var isRendering: Bool = false
    @State private var isExporting: Bool = false
    @State private var isPreparingShare: Bool = false
    @State private var shareFile: ShareablePhotoFile?
    @State private var isComparingOriginal: Bool = false
    @State private var activeToolDrawer: DarkroomTool? = nil
    @State private var activeTuneTab: TuneTab = .light
    @State private var isFrameSheetPresented: Bool = false
    @State private var isDeleteConfirmPresented: Bool = false

    // Zoom, Pan & Horizontal Swipe Navigation
    @State private var zoomScale: CGFloat = 1.0
    @State private var gestureZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var dragStartPan: CGSize = .zero
    @State private var swipeOffsetX: CGFloat = 0

    private enum DarkroomTool {
        case film
        case tune
    }

    private enum TuneTab: String, CaseIterable, Identifiable {
        case light = "LIGHT"
        case color = "COLOR"
        case film = "FILM"

        var id: String { rawValue }
    }

    private var item: RollItem {
        let safeIdx = min(max(currentIndex, 0), max(items.count - 1, 0))
        return items[safeIdx]
    }

    private var activeRecipe: FilmRecipe? {
        appState.recipe(for: item.recipeID)
    }

    private var effectiveZoom: CGFloat {
        min(max(zoomScale * gestureZoomScale, 0.85), 5.0)
    }

    private var isZoomedIn: Bool {
        zoomScale > 1.02 || gestureZoomScale > 1.02
    }

    private var hasPrevious: Bool { currentIndex > 0 }
    private var hasNext: Bool { currentIndex < items.count - 1 }

    var body: some View {
        let palette = appState.palette

        VStack(spacing: 0) {
            topHeaderBar(palette: palette)
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 10)

            // Center Interactive Zoomable & Swipeable Photo Stage
            photoCanvas(palette: palette)
                .padding(.horizontal, 18)

            Spacer(minLength: 8)

            // Optional expandable non-destructive darkroom drawers
            if activeToolDrawer == .film {
                inlineFilmSwitcher(palette: palette)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if activeToolDrawer == .tune {
                tabbedTuneDeck(palette: palette)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Monospace EXIF Telemetry Block (exact rhythm of IMG_9368.JPG)
            VStack(spacing: 4) {
                Text(item.metadata.telemetryLine)
                    .font(KomaFont.mono(12.5, weight: .regular))
                    .tracking(0.4)
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(item.metadata.dimensionsLine)
                    .font(KomaFont.mono(11.5, weight: .regular))
                    .tracking(0.5)
                    .foregroundStyle(palette.inkTertiary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            // Secondary darkroom action pills (Film / Tune / Frame / Favorite / Share / Delete)
            darkroomToolPills(palette: palette)
                .padding(.horizontal, 18)
                .padding(.bottom, 14)

            // Signature Bottom Bar (<  [ ↓ SAVE ]  >) from IMG_9368.JPG
            bottomActionBar(palette: palette)
                .padding(.horizontal, 36)
                .padding(.bottom, 16)
        }
        .background(palette.canvas.ignoresSafeArea())
        .task(id: renderKey) {
            await renderCurrentPreview()
        }
        .onChange(of: item.id) { _, _ in
            renderedPreview = nil
            darkroomHistogram = .empty
            resetZoom(animated: false)
            swipeOffsetX = 0
        }
        .onChange(of: showHistogram) { _, enabled in
            if enabled, let renderedPreview {
                Task {
                    await computeHistogram(from: renderedPreview)
                }
            }
        }
        .sheet(isPresented: $isFrameSheetPresented) {
            FrameStudioSheet(
                appState: appState,
                item: item,
                onUpdate: { updated in
                    appState.updateRollItem(updated)
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $shareFile) { payload in
            ActivityShareSheet(fileURL: payload.fileURL) { completed in
                if completed {
                    appState.showToast("分享完成")
                }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(
            "确定要从暗房永久删除 \(item.metadata.filename) 吗？",
            isPresented: $isDeleteConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("删除照片", role: .destructive) {
                deleteCurrentItem()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var renderKey: String {
        "\(item.id)-\(item.recipeID?.uuidString ?? "none")-\(item.adjustments.hashValue)-\(item.frameOptions.hashValue)-\(isComparingOriginal)"
    }

    // MARK: - Top Header (IMG_9368.JPG Layout)

    private func topHeaderBar(palette: KomaPalette) -> some View {
        HStack(spacing: 8) {
            Button(action: onDismiss) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 26, height: 34, alignment: .leading)
            }
            .buttonStyle(.plain)

            Text(item.metadata.filename)
                .font(KomaFont.mono(14, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.76)

            KomaRecipeBadge(code: item.recipeShortCode, palette: palette)

            Text("\(currentIndex + 1)/\(items.count)")
                .font(KomaFont.mono(12, weight: .regular))
                .foregroundStyle(palette.inkTertiary)

            Spacer(minLength: 4)

            // Half-circle theme toggle (◐)
            KomaThemeToggleButton(appearance: $appState.appearance, palette: palette)

            // Frame / Border quick circle (echoing top-right ring in IMG_9368.JPG)
            Button {
                isFrameSheetPresented = true
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(
                            item.frameOptions.style == .none ? palette.inkTertiary : palette.amberAccent,
                            lineWidth: item.frameOptions.style == .none ? 1.4 : 2.0
                        )
                        .frame(width: 28, height: 28)
                    if item.frameOptions.style != .none {
                        Circle()
                            .fill(palette.amberAccent)
                            .frame(width: 8, height: 8)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("EXIF 相框与水印设置")
        }
    }

    // MARK: - Interactive Zoomable, Pannable & Swipeable Photo Stage

    private func photoCanvas(palette: KomaPalette) -> some View {
        GeometryReader { geo in
            let containerSize = geo.size

            ZStack {
                Group {
                    if let renderedPreview {
                        Image(decorative: renderedPreview, scale: 1.0)
                            .resizable()
                            .scaledToFit()
                    } else {
                        ThumbnailImageView(
                            url: appState.rollStore.thumbnailURL(for: item),
                            revision: appState.thumbnailRevision(for: item.id),
                            maxPixelSize: 900,
                            contentMode: .fit,
                            placeholderColor: palette.surfaceMuted
                        )
                    }
                }
                .scaleEffect(effectiveZoom)
                .offset(
                    x: panOffset.width + (isZoomedIn ? 0 : swipeOffsetX),
                    y: panOffset.height
                )
                .frame(width: containerSize.width, height: containerSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(palette.hairline.opacity(0.8), lineWidth: 0.8)
                )
                .shadow(color: palette.shadow, radius: 18, x: 0, y: 8)
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(count: 2)
                        .onEnded { value in
                            toggleLoupeZoom(at: value.location, in: containerSize)
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            gestureZoomScale = value.magnification
                        }
                        .onEnded { value in
                            let nextScale = min(max(zoomScale * value.magnification, 1.0), 5.0)
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                gestureZoomScale = 1.0
                                if nextScale <= 1.04 {
                                    zoomScale = 1.0
                                    panOffset = .zero
                                } else {
                                    zoomScale = nextScale
                                    panOffset = clampedPan(panOffset, scale: nextScale, in: containerSize)
                                }
                            }
                            dragStartPan = panOffset
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard abs(gestureZoomScale - 1.0) < 0.02 else { return }
                            if zoomScale > 1.02 {
                                let candidate = CGSize(
                                    width: dragStartPan.width + value.translation.width,
                                    height: dragStartPan.height + value.translation.height
                                )
                                panOffset = clampedPan(candidate, scale: zoomScale, in: containerSize)
                            } else {
                                // Only engage horizontal photo swipe when drag is clearly horizontal
                                guard abs(value.translation.width) > abs(value.translation.height) * 1.1 else {
                                    return
                                }
                                let dx = value.translation.width
                                let blockedEdge = (dx > 0 && !hasPrevious) || (dx < 0 && !hasNext)
                                swipeOffsetX = blockedEdge ? dx * 0.22 : dx * 0.85
                            }
                        }
                        .onEnded { value in
                            if zoomScale > 1.02 {
                                dragStartPan = panOffset
                            } else {
                                let dx = value.translation.width
                                let predicted = value.predictedEndTranslation.width
                                if (dx < -55 || predicted < -140), hasNext {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                        swipeOffsetX = 0
                                    }
                                    onSelectID(items[currentIndex + 1].id)
                                } else if (dx > 55 || predicted > 140), hasPrevious {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                        swipeOffsetX = 0
                                    }
                                    onSelectID(items[currentIndex - 1].id)
                                } else {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                        swipeOffsetX = 0
                                    }
                                }
                            }
                        }
                )
                .onLongPressGesture(minimumDuration: 0.28, maximumDistance: 14, pressing: { pressing in
                    if pressing != isComparingOriginal {
                        if pressing {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        isComparingOriginal = pressing
                    }
                }, perform: {})

                // Floating Darkroom Stage Overlays
                VStack {
                    HStack(alignment: .top) {
                        if isComparingOriginal {
                            Text("ORIGINAL")
                                .font(KomaFont.mono(10, weight: .bold))
                                .tracking(1.0)
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.black.opacity(0.72)))
                        } else if showHistogram {
                            HistogramView(data: darkroomHistogram, width: 108, height: 38)
                        } else if isRendering {
                            ProgressView()
                                .tint(palette.amberAccent)
                                .scaleEffect(0.8)
                                .padding(6)
                                .background(Circle().fill(Color.black.opacity(0.45)))
                        }

                        Spacer()

                        if zoomScale > 1.04 {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                resetZoom(animated: true)
                            } label: {
                                Text(String(format: "%.1f×", effectiveZoom))
                                    .font(KomaFont.mono(10.5, weight: .bold))
                                    .foregroundStyle(Color.black)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(Capsule().fill(Color(hex: "#DFA93C")))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("重置缩放至 1 倍")
                        }
                    }
                    .padding(12)

                    Spacer()

                    // Bottom-right quick Histogram toggle + Hold-to-Compare button
                    HStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showHistogram.toggle()
                                }
                            } label: {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(showHistogram ? Color(hex: "#DFA93C") : Color.white.opacity(0.92))
                                    .frame(width: 32, height: 32)
                                    .background(Circle().fill(Color.black.opacity(showHistogram ? 0.72 : 0.46)))
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                showHistogram ? Color(hex: "#DFA93C").opacity(0.7) : Color.white.opacity(0.22),
                                                lineWidth: 0.8
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(showHistogram ? "隐藏暗房直方图" : "显示暗房直方图")

                            // Dedicated press-and-hold Compare Original pill (works even while zoomed)
                            HStack(spacing: 4) {
                                Image(systemName: isComparingOriginal ? "eye.fill" : "eye")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("原图")
                                    .font(KomaFont.mono(10, weight: .semibold))
                            }
                            .foregroundStyle(isComparingOriginal ? Color.black : Color.white.opacity(0.92))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(
                                Capsule().fill(isComparingOriginal ? Color(hex: "#DFA93C") : Color.black.opacity(0.46))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isComparingOriginal ? Color.clear : Color.white.opacity(0.22),
                                        lineWidth: 0.8
                                    )
                            )
                            .contentShape(Capsule())
                            .onLongPressGesture(minimumDuration: 0.05, maximumDistance: 36, pressing: { pressing in
                                if pressing != isComparingOriginal {
                                    if pressing {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    }
                                    isComparingOriginal = pressing
                                }
                            }, perform: {})
                        }
                    }
                    .padding(12)
                }
            }
            .frame(width: containerSize.width, height: containerSize.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toggleLoupeZoom(at point: CGPoint, in containerSize: CGSize) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            if zoomScale > 1.05 {
                zoomScale = 1.0
                panOffset = .zero
                dragStartPan = .zero
            } else {
                let targetScale: CGFloat = 2.5
                zoomScale = targetScale
                let dx = (containerSize.width / 2 - point.x) * (targetScale - 1)
                let dy = (containerSize.height / 2 - point.y) * (targetScale - 1)
                panOffset = clampedPan(CGSize(width: dx, height: dy), scale: targetScale, in: containerSize)
                dragStartPan = panOffset
            }
        }
    }

    private func clampedPan(_ proposed: CGSize, scale: CGFloat, in containerSize: CGSize) -> CGSize {
        let maxX = max(0, (containerSize.width * (scale - 1)) / 2)
        let maxY = max(0, (containerSize.height * (scale - 1)) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    private func resetZoom(animated: Bool) {
        let reset = {
            zoomScale = 1.0
            gestureZoomScale = 1.0
            panOffset = .zero
            dragStartPan = .zero
        }
        if animated {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                reset()
            }
        } else {
            reset()
        }
    }

    // MARK: - Darkroom Secondary Pills

    private func darkroomToolPills(palette: KomaPalette) -> some View {
        HStack(spacing: 7) {
            toolPill("FILM", icon: "camera.filters", isActive: activeToolDrawer == .film, palette: palette) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    activeToolDrawer = (activeToolDrawer == .film) ? nil : .film
                }
            }

            toolPill("TUNE", icon: "slider.horizontal.3", isActive: activeToolDrawer == .tune || !item.adjustments.isIdentity, palette: palette) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    activeToolDrawer = (activeToolDrawer == .tune) ? nil : .tune
                }
            }

            toolPill(
                item.frameOptions.style == .none ? "FRAME" : item.frameOptions.style.shortLabel,
                icon: "rectangle.inset.filled",
                isActive: item.frameOptions.style != .none,
                palette: palette
            ) {
                isFrameSheetPresented = true
            }

            Spacer(minLength: 2)

            // Favorite
            Button {
                var updated = item
                updated.isFavorite.toggle()
                appState.updateRollItem(updated)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 13))
                    .foregroundStyle(item.isFavorite ? palette.amberAccent : palette.inkSecondary)
                    .frame(width: 33, height: 33)
                    .background(Circle().fill(palette.surface))
                    .overlay(Circle().strokeBorder(palette.hairline, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isFavorite ? "取消收藏" : "收藏照片")

            // System Share Sheet (AirDrop / EXIF-preserved file)
            Button {
                guard !isPreparingShare else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                isPreparingShare = true
                let currentItem = item
                Task {
                    if let url = await appState.prepareShareFileURL(for: currentItem) {
                        shareFile = ShareablePhotoFile(fileURL: url)
                    } else {
                        appState.showToast("生成分享文件失败")
                    }
                    isPreparingShare = false
                }
            } label: {
                Group {
                    if isPreparingShare {
                        ProgressView()
                            .tint(palette.amberAccent)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                    }
                }
                .frame(width: 33, height: 33)
                .background(Circle().fill(palette.surface))
                .overlay(Circle().strokeBorder(palette.hairline, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(isPreparingShare)
            .accessibilityLabel("分享照片")

            // Delete
            Button {
                isDeleteConfirmPresented = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 33, height: 33)
                    .background(Circle().fill(palette.surface))
                    .overlay(Circle().strokeBorder(palette.hairline, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除照片")
        }
    }

    private func toolPill(
        _ label: String,
        icon: String,
        isActive: Bool,
        palette: KomaPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                Text(label)
                    .font(KomaFont.mono(10, weight: .semibold))
                    .tracking(0.5)
            }
            .foregroundStyle(isActive ? palette.sandActiveInk : palette.inkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(isActive ? palette.sandActivePill : palette.surface))
            .overlay(Capsule().strokeBorder(isActive ? palette.amberAccent.opacity(0.45) : palette.hairline, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Inline Film Switcher

    private func inlineFilmSwitcher(palette: KomaPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                // Original / Neutral option
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    var updated = item
                    updated.recipeID = nil
                    updated.recipeName = "Original"
                    updated.recipeShortCode = "RAW"
                    appState.updateRollItem(updated)
                } label: {
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(item.recipeID == nil ? palette.amberAccent : palette.hairline, lineWidth: 1.2)
                            .frame(width: 36, height: 48)
                            .overlay(
                                Text("00")
                                    .font(KomaFont.mono(11, weight: .semibold))
                                    .foregroundStyle(palette.inkSecondary)
                            )
                        Text("Original")
                            .font(KomaFont.mono(9.5))
                            .foregroundStyle(item.recipeID == nil ? palette.amberAccent : palette.inkSecondary)
                    }
                }
                .buttonStyle(.plain)

                ForEach(appState.recipes) { recipe in
                    let isSelected = item.recipeID == recipe.id
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        var updated = item
                        updated.recipeID = recipe.id
                        updated.recipeName = recipe.name
                        updated.recipeShortCode = recipe.shortCode
                        appState.updateRollItem(updated)
                    } label: {
                        VStack(spacing: 4) {
                            FilmCanisterView(
                                recipe: recipe,
                                height: 48,
                                showFavoriteStar: false,
                                showShadow: false,
                                isSelected: isSelected
                            )
                            Text(recipe.name)
                                .font(KomaFont.mono(9.5, weight: isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? palette.amberAccent : palette.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
    }

    // MARK: - Full Tabbed Darkroom Tune Deck (LIGHT / COLOR / FILM)

    private func tabHasEdits(_ tab: TuneTab) -> Bool {
        let a = item.adjustments
        switch tab {
        case .light:
            return abs(a.exposureDelta) > 0.001 ||
                abs(a.contrastDelta) > 0.001 ||
                abs(a.highlightsDelta) > 0.001 ||
                abs(a.shadowsDelta) > 0.001 ||
                abs(a.fadeDelta) > 0.001
        case .color:
            return abs(a.temperatureDelta) > 1.0 || abs(a.saturationDelta) > 0.001
        case .film:
            return abs(a.grainDelta) > 0.001 ||
                abs(a.halationDelta) > 0.001 ||
                abs(a.vignetteDelta) > 0.001
        }
    }

    private func tabbedTuneDeck(palette: KomaPalette) -> some View {
        VStack(spacing: 10) {
            // Sub-tab switcher + Reset
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(TuneTab.allCases) { tab in
                        let selected = activeTuneTab == tab
                        let modified = tabHasEdits(tab)
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                activeTuneTab = tab
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(tab.rawValue)
                                    .font(KomaFont.mono(10, weight: selected ? .bold : .medium))
                                    .tracking(0.8)
                                if modified {
                                    Circle()
                                        .fill(palette.amberAccent)
                                        .frame(width: 4.5, height: 4.5)
                                }
                            }
                            .foregroundStyle(selected ? palette.primaryPillText : palette.inkSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(selected ? palette.primaryPillFill : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule().fill(palette.surfaceMuted))

                Spacer()

                if !item.adjustments.isIdentity {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        var updated = item
                        updated.adjustments = .identity
                        appState.updateRollItem(updated)
                    } label: {
                        Text("RESET")
                            .font(KomaFont.mono(10, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(palette.amberAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Tabbed Sliders
            VStack(spacing: 7) {
                switch activeTuneTab {
                case .light:
                    tuneRow("EV", value: bindingFor(\.exposureDelta), range: -1.5...1.5, format: "%+.2f", palette: palette)
                    tuneRow("CONTRAST", value: bindingFor(\.contrastDelta), range: -0.35...0.35, format: "%+.2f", palette: palette)
                    tuneRow("HIGHLIGHT", value: bindingFor(\.highlightsDelta), range: -0.8...0.8, format: "%+.2f", palette: palette)
                    tuneRow("SHADOWS", value: bindingFor(\.shadowsDelta), range: -0.8...0.8, format: "%+.2f", palette: palette)
                    tuneRow("FADE", value: bindingFor(\.fadeDelta), range: -0.15...0.25, format: "%+.2f", palette: palette)
                case .color:
                    tuneRow("TEMP", value: bindingFor(\.temperatureDelta), range: -1000...1000, format: "%+.0fK", palette: palette)
                    tuneRow("SAT", value: bindingFor(\.saturationDelta), range: -0.6...0.6, format: "%+.2f", palette: palette)
                case .film:
                    tuneRow("GRAIN", value: bindingFor(\.grainDelta), range: -0.3...0.5, format: "%+.2f", palette: palette)
                    tuneRow("HALATION", value: bindingFor(\.halationDelta), range: -0.3...0.5, format: "%+.2f", palette: palette)
                    tuneRow("VIGNETTE", value: bindingFor(\.vignetteDelta), range: -0.3...0.5, format: "%+.2f", palette: palette)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
    }

    private func tuneRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String,
        palette: KomaPalette
    ) -> some View {
        let isEdited = abs(value.wrappedValue) > 0.005
        return HStack(spacing: 10) {
            Text(title)
                .font(KomaFont.mono(9.5, weight: isEdited ? .semibold : .medium))
                .foregroundStyle(isEdited ? palette.amberAccent : palette.inkSecondary)
                .frame(width: 66, alignment: .leading)
                .onTapGesture(count: 2) {
                    UISelectionFeedbackGenerator().selectionChanged()
                    value.wrappedValue = 0.0
                }
            Slider(value: value, in: range)
                .tint(palette.amberAccent)
            Text(String(format: format, value.wrappedValue))
                .font(KomaFont.mono(10, weight: .semibold))
                .foregroundStyle(isEdited ? palette.inkPrimary : palette.inkSecondary)
                .frame(width: 50, alignment: .trailing)
        }
    }

    private func bindingFor(_ keyPath: WritableKeyPath<RecipeAdjustments, Double>) -> Binding<Double> {
        Binding(
            get: { item.adjustments[keyPath: keyPath] },
            set: { newValue in
                var updated = item
                updated.adjustments[keyPath: keyPath] = newValue
                appState.updateRollItem(updated)
            }
        )
    }

    // MARK: - Bottom Bar (< [ ↓ SAVE ] >)

    private func bottomActionBar(palette: KomaPalette) -> some View {
        HStack {
            Button {
                if hasPrevious {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onSelectID(items[currentIndex - 1].id)
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(hasPrevious ? palette.inkPrimary : palette.inkTertiary.opacity(0.45))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!hasPrevious)

            Spacer()

            Button {
                guard !isExporting else { return }
                isExporting = true
                Task {
                    _ = await appState.exportToPhotos(item: item)
                    isExporting = false
                }
            } label: {
                HStack(spacing: 9) {
                    if isExporting {
                        ProgressView()
                            .tint(palette.primaryPillText)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(isExporting ? "SAVING" : "SAVE")
                        .font(KomaFont.mono(13.5, weight: .semibold))
                        .tracking(1.6)
                }
                .foregroundStyle(palette.primaryPillText)
                .padding(.horizontal, 38)
                .padding(.vertical, 14)
                .background(
                    Capsule()
                        .fill(palette.primaryPillFill)
                        .shadow(color: palette.shadow, radius: 12, x: 0, y: 5)
                )
            }
            .buttonStyle(.plain)
            .disabled(isExporting)

            Spacer()

            Button {
                if hasNext {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onSelectID(items[currentIndex + 1].id)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(hasNext ? palette.inkPrimary : palette.inkTertiary.opacity(0.45))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!hasNext)
        }
    }

    private func renderCurrentPreview() async {
        isRendering = true
        let currentItem = item
        let recipe = activeRecipe
        let store = appState.rollStore
        let pipeline = appState.filmPipeline
        let compareOriginal = isComparingOriginal
        let needsHistogram = showHistogram
        let ciContext = appState.cameraEngine.previewBridge.ciContext

        let result: (CGImage?, HistogramData?) = await Task.detached(priority: .userInitiated) {
            let rendered = AppState.renderItem(
                item: currentItem,
                recipe: recipe,
                rollStore: store,
                pipeline: pipeline,
                includeFrame: !compareOriginal,
                showOriginalUnedited: compareOriginal,
                maxDimension: 1600
            )
            var hist: HistogramData?
            if needsHistogram, let rendered {
                let calc = HistogramCalculator(context: ciContext)
                hist = calc.compute(from: CIImage(cgImage: rendered))
            }
            return (rendered, hist)
        }.value

        if !Task.isCancelled {
            renderedPreview = result.0
            if let hist = result.1 {
                darkroomHistogram = hist
            }
            isRendering = false
        }
    }

    private func computeHistogram(from image: CGImage) async {
        let ciContext = appState.cameraEngine.previewBridge.ciContext
        let computed: HistogramData = await Task.detached(priority: .userInitiated) {
            let calc = HistogramCalculator(context: ciContext)
            return calc.compute(from: CIImage(cgImage: image))
        }.value

        if !Task.isCancelled {
            darkroomHistogram = computed
        }
    }

    private func deleteCurrentItem() {
        let deletingID = item.id
        let nextTargetID: UUID?
        if items.count <= 1 {
            nextTargetID = nil
        } else if currentIndex < items.count - 1 {
            nextTargetID = items[currentIndex + 1].id
        } else {
            nextTargetID = items[currentIndex - 1].id
        }

        appState.deleteRollItem(id: deletingID)
        if let nextTargetID {
            onSelectID(nextTargetID)
        } else {
            onDismiss()
        }
    }
}
