import SwiftUI
import CoreImage
import UniformTypeIdentifiers
import KomaCore

struct RecipeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var appState: AppState
    let existingRecipe: FilmRecipe?
    let isDuplicateMode: Bool

    @State private var name: String
    @State private var shortCode: String
    @State private var filmBase: String
    @State private var isoLabel: String
    @State private var canister: CanisterPalette
    @State private var params: RecipeParameters
    @State private var isCreatingCopy: Bool

    @State private var sourceCIImage: CIImage?
    @State private var originalPreviewImage: CGImage?
    @State private var gradedPreviewImage: CGImage?
    @State private var isComparingOriginal: Bool = false
    @State private var isLUTPickerPresented: Bool = false

    @FocusState private var focusedField: EditorField?

    private enum EditorField: Hashable {
        case name, shortCode, filmBase, isoLabel
    }

    private static let canisterPresets: [CanisterPalette] = [
        CanisterPalette(bodyPrimaryHex: "#2A4A3E", bodySecondaryHex: "#F0ECE2", accentHex: "#C65A32", labelTextHex: "#1D2421", stripeStyle: .splitBlock),
        CanisterPalette(bodyPrimaryHex: "#D4A048", bodySecondaryHex: "#F1E3C2", accentHex: "#A86C24", labelTextHex: "#2C2214", stripeStyle: .multiStripe),
        CanisterPalette(bodyPrimaryHex: "#2F4353", bodySecondaryHex: "#EDEBE6", accentHex: "#B54A35", labelTextHex: "#1E2226", stripeStyle: .classicBand),
        CanisterPalette(bodyPrimaryHex: "#8C3B34", bodySecondaryHex: "#F4EFE8", accentHex: "#D4A048", labelTextHex: "#241917", stripeStyle: .splitBlock),
        CanisterPalette(bodyPrimaryHex: "#1B1B1B", bodySecondaryHex: "#D8D6D0", accentHex: "#C99A3B", labelTextHex: "#F5F4F0", stripeStyle: .minimalDark),
    ]

    init(appState: AppState, existingRecipe: FilmRecipe?, isDuplicateMode: Bool = false) {
        self.appState = appState
        self.existingRecipe = existingRecipe
        self.isDuplicateMode = isDuplicateMode

        let shouldFork = isDuplicateMode || (existingRecipe?.isBuiltIn == true)
        _isCreatingCopy = State(initialValue: shouldFork)

        if let existing = existingRecipe {
            _name = State(initialValue: shouldFork ? "\(existing.name) +" : existing.name)
            _shortCode = State(initialValue: existing.shortCode)
            _filmBase = State(initialValue: existing.filmBase)
            _isoLabel = State(initialValue: existing.isoLabel)
            _canister = State(initialValue: existing.canister)
            _params = State(initialValue: existing.parameters)
        } else {
            _name = State(initialValue: "Studio 400")
            _shortCode = State(initialValue: "S4")
            _filmBase = State(initialValue: "Custom Film")
            _isoLabel = State(initialValue: "400")
            _canister = State(initialValue: Self.canisterPresets[0])
            _params = State(initialValue: RecipeParameters())
        }
    }

    private var isEditingExistingCustom: Bool {
        existingRecipe != nil && existingRecipe?.isBuiltIn == false && !isCreatingCopy
    }

    private var draftRecipe: FilmRecipe {
        let trimmedShort = String(shortCode.trimmingCharacters(in: .whitespacesAndNewlines).prefix(3)).uppercased()
        return FilmRecipe(
            id: isEditingExistingCustom ? existingRecipe!.id : UUID(),
            slug: isEditingExistingCustom ? existingRecipe!.slug : "custom-\(UUID().uuidString.prefix(8))",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Custom Film" : name.trimmingCharacters(in: .whitespacesAndNewlines),
            shortCode: trimmedShort.isEmpty ? "CF" : trimmedShort,
            filmBase: filmBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Custom" : filmBase.trimmingCharacters(in: .whitespacesAndNewlines),
            isoLabel: isoLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "400" : isoLabel.trimmingCharacters(in: .whitespacesAndNewlines),
            exposures: 36,
            isFavorite: isEditingExistingCustom ? (existingRecipe?.isFavorite ?? false) : false,
            isBuiltIn: false,
            canister: canister,
            parameters: params.clamped()
        )
    }

    private var displayedPreview: CGImage? {
        isComparingOriginal ? (originalPreviewImage ?? gradedPreviewImage) : gradedPreviewImage
    }

    var body: some View {
        let palette = appState.palette

        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    // Live rendered preview (Hold-to-Compare Original vs Graded) + tactile canister badge
                    HStack(spacing: 14) {
                        ZStack(alignment: .topLeading) {
                            Group {
                                if let displayedPreview {
                                    Image(decorative: displayedPreview, scale: 1.0)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    palette.surfaceMuted
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 164)
                            .clipped()

                            // Top-left ORIGINAL / GRADED pill badge
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(isComparingOriginal ? Color.white : palette.amberAccent)
                                    .frame(width: 5, height: 5)
                                Text(isComparingOriginal ? "ORIGINAL" : "HOLD TO COMPARE")
                                    .font(KomaFont.mono(8.5, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(Color.white)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.56)))
                            .padding(8)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 164)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(isComparingOriginal ? palette.amberAccent : palette.hairline, lineWidth: isComparingOriginal ? 1.4 : 0.8)
                        )
                        .contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 0.08, maximumDistance: 40, pressing: { pressing in
                            if pressing != isComparingOriginal {
                                if pressing {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                isComparingOriginal = pressing
                            }
                        }, perform: {})

                        FilmCanisterView(
                            recipe: draftRecipe,
                            height: 120,
                            showFavoriteStar: false,
                            showShadow: true
                        )
                        .frame(width: 84)
                    }

                    // Quick Action Row: Duplicate & Customize / Reset Parameters
                    HStack(spacing: 10) {
                        if isEditingExistingCustom {
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                isCreatingCopy = true
                                if !name.hasSuffix("+") && !name.hasSuffix("Copy") {
                                    name = "\(name) +"
                                }
                                appState.showToast("已切换为复制新配方模式")
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11, weight: .medium))
                                    Text("复制并另存")
                                        .font(KomaFont.mono(11, weight: .semibold))
                                }
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.surface))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                params = RecipeParameters.neutral
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 11, weight: .medium))
                                Text("重置参数")
                                    .font(KomaFont.mono(11, weight: .semibold))
                            }
                            .foregroundStyle(params == .neutral ? palette.inkTertiary : palette.amberAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.surface))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .disabled(params == .neutral)

                        if let base = existingRecipe, params != base.parameters {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    params = base.parameters
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "gobackward")
                                        .font(.system(size: 11, weight: .medium))
                                    Text("还原母版")
                                        .font(KomaFont.mono(11, weight: .semibold))
                                }
                                .foregroundStyle(palette.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.surface))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Canister shell style picker
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CANISTER SHELL")
                            .font(KomaFont.mono(11, weight: .semibold))
                            .tracking(1.2)
                            .foregroundStyle(palette.inkSecondary)

                        HStack(spacing: 12) {
                            ForEach(Self.canisterPresets, id: \.self) { preset in
                                let selected = preset == canister
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    canister = preset
                                } label: {
                                    HStack(spacing: 0) {
                                        Color(hex: preset.bodyPrimaryHex)
                                        Color(hex: preset.bodySecondaryHex)
                                        Color(hex: preset.accentHex).frame(width: 6)
                                    }
                                    .frame(width: 44, height: 28)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(selected ? palette.amberAccent : palette.hairline, lineWidth: selected ? 2 : 0.8)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Recipe Identity
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            editorTextField("配方名", text: $name, field: .name, palette: palette)
                            editorTextField("徽标 (2-3字)", text: $shortCode, field: .shortCode, palette: palette)
                                .frame(width: 112)
                        }
                        HStack(spacing: 10) {
                            editorTextField("胶片分类", text: $filmBase, field: .filmBase, palette: palette)
                            editorTextField("ISO 标号", text: $isoLabel, field: .isoLabel, palette: palette)
                                .frame(width: 112)
                        }
                    }

                    // 3D LUT attachment
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("3D LUT (.cube)")
                                .font(KomaFont.mono(11.5, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(params.lutFileName ?? "未挂载外部 LUT")
                                .font(KomaFont.mono(11))
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if params.lutFileName != nil {
                            Button("移除") {
                                params.lutFileName = nil
                            }
                            .font(KomaFont.mono(11, weight: .medium))
                            .foregroundStyle(palette.terracottaActiveInk)
                            .padding(.trailing, 8)
                        }
                        Button {
                            focusedField = nil
                            isLUTPickerPresented = true
                        } label: {
                            Text("选择 .cube")
                                .font(KomaFont.mono(11, weight: .semibold))
                                .foregroundStyle(palette.primaryPillText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(palette.primaryPillFill))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))

                    // Color Grading Sliders
                    VStack(spacing: 14) {
                        Toggle("黑白银盐模式 (Monochrome)", isOn: $params.isMonochrome)
                            .font(KomaFont.sans(13.5, weight: .medium))
                            .tint(palette.amberAccent)

                        if params.lutFileName != nil {
                            sliderRow("LUT 强度", value: $params.lutIntensity, range: 0...1, format: "%.0f%%", multiplier: 100, defaultValue: 1.0, palette: palette)
                        }

                        sliderRow("曝光 EV", value: $params.exposureEV, range: -1.5...1.5, format: "%+.2f", defaultValue: 0.0, palette: palette)
                        sliderRow("对比度", value: $params.contrast, range: 0.7...1.45, format: "%.2f", defaultValue: 1.0, palette: palette)
                        if !params.isMonochrome {
                            sliderRow("饱和度", value: $params.saturation, range: 0.0...1.5, format: "%.2f", defaultValue: 1.0, palette: palette)
                            sliderRow("色温偏移", value: $params.temperatureShift, range: -1200...1200, format: "%+.0fK", defaultValue: 0.0, palette: palette)
                            sliderRow("色调偏移", value: $params.tintShift, range: -35...35, format: "%+.0f", defaultValue: 0.0, palette: palette)
                            sliderRow("高光暖调", value: $params.warmHighlightAmount, range: -0.6...0.6, format: "%+.2f", defaultValue: 0.0, palette: palette)
                            sliderRow("暗部冷调", value: $params.coolShadowAmount, range: -0.6...0.6, format: "%+.2f", defaultValue: 0.0, palette: palette)
                        }
                        sliderRow("高光压制", value: $params.highlights, range: -0.8...0.8, format: "%+.2f", defaultValue: 0.0, palette: palette)
                        sliderRow("阴影提亮", value: $params.shadows, range: -0.8...0.8, format: "%+.2f", defaultValue: 0.0, palette: palette)
                        sliderRow("胶片褪色", value: $params.fade, range: 0.0...0.20, format: "%.2f", defaultValue: 0.0, palette: palette)
                        sliderRow("银盐颗粒", value: $params.grainAmount, range: 0.0...0.75, format: "%.0f%%", multiplier: 100, defaultValue: 0.0, palette: palette)
                        sliderRow("红晕 Halation", value: $params.halationAmount, range: 0.0...0.80, format: "%.0f%%", multiplier: 100, defaultValue: 0.0, palette: palette)
                        sliderRow("光学暗角", value: $params.vignetteIntensity, range: 0.0...0.65, format: "%.0f%%", multiplier: 100, defaultValue: 0.0, palette: palette)
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.canvas)
            .navigationTitle(isEditingExistingCustom ? "编辑胶片配方" : (existingRecipe != nil ? "复制并自定义" : "新建胶片配方"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        focusedField = nil
                        dismiss()
                    }
                    .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        focusedField = nil
                        appState.saveCustomRecipe(draftRecipe)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.amberAccent)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        focusedField = nil
                    }
                    .font(KomaFont.sans(14, weight: .semibold))
                    .foregroundStyle(palette.amberAccent)
                }
            }
            .task {
                await loadPreviewSource()
                await renderGradedPreview()
            }
            .task(id: params) {
                guard sourceCIImage != nil else { return }
                await renderGradedPreview()
            }
            .fileImporter(
                isPresented: $isLUTPickerPresented,
                allowedContentTypes: [
                    UTType(filenameExtension: "cube") ?? .plainText,
                    .plainText,
                    .data,
                ],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    do {
                        let saved = try appState.importCubeLUT(from: url)
                        params.lutFileName = saved
                    } catch {
                        appState.showToast("LUT 解析失败：\(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func editorTextField(
        _ placeholder: String,
        text: Binding<String>,
        field: EditorField,
        palette: KomaPalette
    ) -> some View {
        TextField(placeholder, text: text)
            .font(KomaFont.mono(13, weight: .medium))
            .foregroundStyle(palette.inkPrimary)
            .focused($focusedField, equals: field)
            .submitLabel(.done)
            .onSubmit { focusedField = nil }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.surface))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(focusedField == field ? palette.amberAccent : palette.hairline, lineWidth: focusedField == field ? 1.2 : 0.8)
            )
    }

    private func sliderRow(
        _ label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String,
        multiplier: Double = 1.0,
        defaultValue: Double,
        palette: KomaPalette
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                    .font(KomaFont.sans(12.5, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .onTapGesture(count: 2) {
                        UISelectionFeedbackGenerator().selectionChanged()
                        value.wrappedValue = defaultValue
                    }
                Spacer()
                Text(String(format: format, value.wrappedValue * multiplier))
                    .font(KomaFont.mono(11.5, weight: .semibold))
                    .foregroundStyle(abs(value.wrappedValue - defaultValue) > 0.005 ? palette.amberAccent : palette.inkSecondary)
            }
            Slider(value: value, in: range)
                .tint(palette.amberAccent)
        }
    }

    private func loadPreviewSource() async {
        let latest = appState.rollItems.first
        let store = appState.rollStore
        let pipeline = appState.filmPipeline

        let result: (CIImage, CGImage?) = await Task.detached(priority: .userInitiated) {
            var baseCI: CIImage
            if let latest, let originalCI = store.loadOriginalCIImage(for: latest) {
                let maxSide = max(originalCI.extent.width, originalCI.extent.height)
                if maxSide > 540 {
                    let scale = 540.0 / maxSide
                    baseCI = originalCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                } else {
                    baseCI = originalCI
                }
            } else {
                baseCI = Self.makeStudioSampleCIImage()
            }
            let originalCG = pipeline.renderCGImage(from: baseCI, parameters: .neutral, aspectRatio: nil)
            return (baseCI, originalCG)
        }.value

        guard !Task.isCancelled else { return }
        sourceCIImage = result.0
        originalPreviewImage = result.1
    }

    private func renderGradedPreview() async {
        guard let baseCI = sourceCIImage else { return }
        let currentParams = params.clamped()
        let pipeline = appState.filmPipeline

        let rendered: CGImage? = await Task.detached(priority: .userInitiated) {
            pipeline.renderCGImage(from: baseCI, parameters: currentParams, aspectRatio: nil)
        }.value

        guard !Task.isCancelled else { return }
        gradedPreviewImage = rendered
    }

    /// Generates a rich multi-tone color chart + warm specular highlight swatch when Roll is empty.
    nonisolated private static func makeStudioSampleCIImage() -> CIImage {
        let size = CGSize(width: 360, height: 240)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let img = renderer.image { ctx in
            let colors = [
                UIColor(red: 0.16, green: 0.25, blue: 0.36, alpha: 1).cgColor,
                UIColor(red: 0.78, green: 0.62, blue: 0.45, alpha: 1).cgColor,
                UIColor(red: 0.96, green: 0.89, blue: 0.78, alpha: 1).cgColor,
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
                ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            // Bright specular sun dot to preview Halation & highlight rolloff
            UIColor(red: 1.0, green: 0.98, blue: 0.92, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 248, y: 34, width: 52, height: 52))

            // Color reference blocks (skin, foliage, sky, crimson, deep charcoal)
            let swatches: [UIColor] = [
                UIColor(red: 0.84, green: 0.64, blue: 0.52, alpha: 1),
                UIColor(red: 0.28, green: 0.48, blue: 0.36, alpha: 1),
                UIColor(red: 0.32, green: 0.52, blue: 0.72, alpha: 1),
                UIColor(red: 0.76, green: 0.28, blue: 0.24, alpha: 1),
                UIColor(red: 0.12, green: 0.12, blue: 0.13, alpha: 1),
            ]
            for (i, swatch) in swatches.enumerated() {
                swatch.setFill()
                ctx.cgContext.fill(CGRect(x: 18 + CGFloat(i) * 64, y: 170, width: 54, height: 50))
            }
        }
        return CIImage(image: img) ?? CIImage(color: .gray).cropped(to: CGRect(origin: .zero, size: size))
    }
}
