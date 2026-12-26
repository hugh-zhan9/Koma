import SwiftUI
import KomaCore

/// Editorial EXIF Frame & Retro Date Watermark Studio sheet.
struct FrameStudioSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var appState: AppState
    let item: RollItem
    let onUpdate: (RollItem) -> Void

    @State private var options: FrameOptions
    @State private var previewCGImage: CGImage?
    @State private var isRenderingPreview: Bool = false
    @FocusState private var isCaptionFocused: Bool

    init(appState: AppState, item: RollItem, onUpdate: @escaping (RollItem) -> Void) {
        self.appState = appState
        self.item = item
        self.onUpdate = onUpdate
        _options = State(initialValue: item.frameOptions)
    }

    var body: some View {
        let palette = appState.palette

        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    // Live framed preview
                    ZStack {
                        if let previewCGImage {
                            Image(decorative: previewCGImage, scale: 1.0)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .shadow(color: palette.shadow, radius: 14, x: 0, y: 6)
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(palette.surfaceMuted)
                                .frame(height: 260)
                        }

                        if isRenderingPreview {
                            ProgressView()
                                .tint(palette.amberAccent)
                                .padding(10)
                                .background(Circle().fill(palette.surface.opacity(0.86)))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 290)
                    .padding(.top, 4)

                    // Frame style strip
                    VStack(alignment: .leading, spacing: 10) {
                        Text("FRAME PRESET")
                            .font(KomaFont.mono(11, weight: .semibold))
                            .tracking(1.2)
                            .foregroundStyle(palette.inkSecondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(PhotoFrameStyle.allCases) { style in
                                    let selected = options.style == style
                                    Button {
                                        UISelectionFeedbackGenerator().selectionChanged()
                                        options.style = style
                                    } label: {
                                        VStack(spacing: 6) {
                                            frameStyleMiniGlyph(style: style, selected: selected, palette: palette)
                                            Text(style.displayName)
                                                .font(KomaFont.sans(11.5, weight: selected ? .semibold : .regular))
                                                .foregroundStyle(selected ? palette.inkPrimary : palette.inkSecondary)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(selected ? palette.sandActivePill : palette.surface)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(selected ? palette.amberAccent : palette.hairline, lineWidth: selected ? 1.4 : 0.8)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Frame detail options
                    VStack(spacing: 14) {
                        if options.style != .none && options.style != .dateStamp {
                            Toggle("暗房黑边画纸", isOn: $options.darkSurface)
                            Toggle("显示机型标识（\(item.metadata.deviceModel)）", isOn: $options.showDeviceModel)
                            Toggle("显示胶片徽章（\(item.recipeShortCode)）", isOn: $options.showRecipeBadge)
                            Toggle("显示 EXIF 参数", isOn: $options.showExifParams)
                        }

                        if options.style != .dateStamp {
                            Toggle("叠加 90s 复古日期戳（\(item.metadata.quartzDateStamp)）", isOn: $options.showDateStamp)
                        }

                        if options.style == .galleryMat || options.style == .polaroid || options.style == .leicaPlate {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("自定义注脚（可选）")
                                        .font(KomaFont.mono(11, weight: .medium))
                                        .foregroundStyle(palette.inkSecondary)
                                    Spacer()
                                    if !options.customCaption.isEmpty {
                                        Button("清空") {
                                            options.customCaption = ""
                                        }
                                        .font(KomaFont.mono(10.5, weight: .medium))
                                        .foregroundStyle(palette.inkTertiary)
                                    }
                                }
                                TextField("例如：Tokyo · Late Autumn", text: $options.customCaption)
                                    .font(KomaFont.mono(13))
                                    .focused($isCaptionFocused)
                                    .submitLabel(.done)
                                    .onSubmit { isCaptionFocused = false }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(palette.surfaceMuted))
                            }
                        }
                    }
                    .font(KomaFont.sans(13.5, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .tint(palette.amberAccent)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.canvas)
            .navigationTitle("EXIF 相框与水印")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        isCaptionFocused = false
                        dismiss()
                    }
                    .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        isCaptionFocused = false
                        var updated = item
                        updated.frameOptions = options
                        onUpdate(updated)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.amberAccent)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        isCaptionFocused = false
                    }
                    .font(KomaFont.sans(14, weight: .semibold))
                    .foregroundStyle(palette.amberAccent)
                }
            }
            .task(id: options) {
                await renderPreview()
            }
        }
    }

    private func frameStyleMiniGlyph(style: PhotoFrameStyle, selected: Bool, palette: KomaPalette) -> some View {
        let borderColor = selected ? palette.amberAccent : palette.inkSecondary
        return ZStack {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(borderColor, lineWidth: 1.1)
                .frame(width: 34, height: 42)

            switch style {
            case .none:
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(borderColor.opacity(0.25))
                    .frame(width: 28, height: 36)
            case .galleryMat:
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1.5).fill(borderColor.opacity(0.30)).frame(width: 22, height: 26)
                    Capsule().fill(borderColor.opacity(0.6)).frame(width: 14, height: 1.5)
                }
            case .leicaPlate:
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1.5).fill(borderColor.opacity(0.30)).frame(width: 28, height: 27)
                    HStack(spacing: 6) {
                        Capsule().fill(borderColor).frame(width: 8, height: 2)
                        Capsule().fill(borderColor.opacity(0.5)).frame(width: 12, height: 1.5)
                    }
                }
            case .polaroid:
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1.5).fill(borderColor.opacity(0.30)).frame(width: 24, height: 22)
                    Capsule().fill(borderColor.opacity(0.6)).frame(width: 16, height: 1.5)
                }
                .offset(y: -2)
            case .dateStamp:
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(borderColor.opacity(0.25))
                        .frame(width: 28, height: 36)
                    Text("'26")
                        .font(KomaFont.mono(6.5, weight: .bold))
                        .foregroundStyle(Color(hex: "#F28B30"))
                        .padding(2)
                }
            }
        }
    }

    private func renderPreview() async {
        isRenderingPreview = true
        var previewItem = item
        previewItem.frameOptions = options
        let recipe = appState.recipe(for: item.recipeID)
        let store = appState.rollStore
        let pipeline = appState.filmPipeline

        let rendered: CGImage? = await Task.detached(priority: .userInitiated) {
            AppState.renderItem(
                item: previewItem,
                recipe: recipe,
                rollStore: store,
                pipeline: pipeline,
                includeFrame: true,
                showOriginalUnedited: false,
                maxDimension: 900
            )
        }.value

        if !Task.isCancelled {
            previewCGImage = rendered
            isRenderingPreview = false
        }
    }
}
