import SwiftUI
import UniformTypeIdentifiers
import KomaCore

struct StyleLibraryView: View {
    @Bindable var appState: AppState

    @State private var selectedSourceSegment: SourceSegment = .all
    @State private var selectedCategory: String = "All"
    @State private var editorPresentation: RecipeEditorPresentation?
    @State private var isLUTImporterPresented: Bool = false

    private enum SourceSegment: String, CaseIterable {
        case all = "ALL"
        case custom = "CUSTOM"
    }

    private struct RecipeEditorPresentation: Identifiable {
        let id = UUID()
        let existingRecipe: FilmRecipe?
        let isDuplicate: Bool
    }

    private var availableCategories: [String] {
        var bases: [String] = []
        for recipe in appState.recipes {
            if !bases.contains(recipe.filmBase) {
                bases.append(recipe.filmBase)
            }
        }
        return ["All", "★"] + bases
    }

    private var filteredRecipes: [FilmRecipe] {
        appState.recipes.filter { recipe in
            if selectedSourceSegment == .custom && recipe.isBuiltIn {
                return false
            }
            if selectedCategory == "All" {
                return true
            }
            if selectedCategory == "★" {
                return recipe.isFavorite
            }
            return recipe.filmBase == selectedCategory
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    var body: some View {
        let palette = appState.palette

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                headerBar(palette: palette)
                heroActiveCanister(palette: palette)
                recipesHeader(palette: palette)
                categoryFilterBar(palette: palette)
                canisterGrid(palette: palette)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 108) // clear floating bottom pill tab bar
        }
        .background(palette.canvas)
        .sheet(item: $editorPresentation) { presentation in
            RecipeEditorSheet(
                appState: appState,
                existingRecipe: presentation.existingRecipe,
                isDuplicateMode: presentation.isDuplicate
            )
        }
        .fileImporter(
            isPresented: $isLUTImporterPresented,
            allowedContentTypes: [
                UTType(filenameExtension: "cube") ?? .plainText,
                .plainText,
                .data,
            ],
            allowsMultipleSelection: false
        ) { result in
            handleLUTImport(result)
        }
    }

    // MARK: - Header (IMG_9369.JPG Aesthetic)

    private func headerBar(palette: KomaPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                KomaWordmark(palette: palette, size: 28)
                Spacer()
                HStack(spacing: 10) {
                    KomaCircleButton(
                        systemName: "cube.transparent",
                        palette: palette,
                        size: 40,
                        iconSize: 16
                    ) {
                        isLUTImporterPresented = true
                    }
                    .accessibilityLabel("导入 .cube 3D LUT")

                    KomaThemeToggleButton(appearance: $appState.appearance, palette: palette)
                        .frame(width: 40, height: 40)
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

            // Editorial segmented pill (inspired by FUJI | SONY switch)
            HStack(spacing: 4) {
                ForEach(SourceSegment.allCases, id: \.self) { segment in
                    let isSelected = selectedSourceSegment == segment
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            selectedSourceSegment = segment
                        }
                    } label: {
                        Text(segment.rawValue)
                            .font(KomaFont.mono(11.5, weight: isSelected ? .semibold : .medium))
                            .tracking(0.8)
                            .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(isSelected ? palette.surface : Color.clear)
                                    .shadow(color: isSelected ? palette.shadow : .clear, radius: 4, x: 0, y: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(palette.surfaceMuted))
        }
    }

    // MARK: - Hero Active Film Showcase

    private func heroActiveCanister(palette: KomaPalette) -> some View {
        let active = appState.activeRecipe

        return VStack(spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                appState.selectedTab = .shoot
            } label: {
                VStack(spacing: 14) {
                    FilmCanisterView(
                        recipe: active,
                        height: 128,
                        showFavoriteStar: false,
                        showShadow: true,
                        isSelected: false
                    )
                    .padding(.top, 8)

                    VStack(spacing: 5) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(palette.inkPrimary)
                                .frame(width: 6, height: 6)
                            Text("\(active.name.uppercased()) · ISO \(active.isoLabel)")
                                .font(KomaFont.mono(15, weight: .semibold))
                                .tracking(1.0)
                                .foregroundStyle(palette.inkPrimary)
                        }

                        Text("TAP CANISTER · LOAD INTO VIEWFINDER")
                            .font(KomaFont.mono(10.5, weight: .regular))
                            .tracking(1.6)
                            .foregroundStyle(palette.inkTertiary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
            .buttonStyle(.plain)

            // Quick customize pill for active film
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                editorPresentation = RecipeEditorPresentation(
                    existingRecipe: active,
                    isDuplicate: active.isBuiltIn
                )
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: active.isBuiltIn ? "doc.on.doc" : "slider.horizontal.3")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(active.isBuiltIn ? "DUPLICATE & CUSTOMIZE" : "EDIT RECIPE")
                        .font(KomaFont.mono(10, weight: .semibold))
                        .tracking(0.8)
                }
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.surface))
                .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Recipes Header & Category Chips

    private func recipesHeader(palette: KomaPalette) -> some View {
        HStack(alignment: .center) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Recipes")
                    .font(KomaFont.mono(19, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                Text("\(filteredRecipes.count)")
                    .font(KomaFont.mono(14, weight: .regular))
                    .foregroundStyle(palette.inkTertiary)
            }
            Spacer()
            KomaCircleButton(
                systemName: "plus",
                palette: palette,
                size: 40,
                iconSize: 16
            ) {
                editorPresentation = RecipeEditorPresentation(existingRecipe: nil, isDuplicate: false)
            }
            .accessibilityLabel("新建胶片配方")
        }
    }

    private func categoryFilterBar(palette: KomaPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(availableCategories, id: \.self) { category in
                    let isSelected = selectedCategory == category
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedCategory = category
                        }
                    } label: {
                        Group {
                            if category == "★" {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 11.5))
                            } else {
                                Text(category)
                                    .font(KomaFont.mono(12, weight: isSelected ? .semibold : .regular))
                            }
                        }
                        .foregroundStyle(isSelected ? palette.primaryPillText : palette.inkSecondary)
                        .padding(.horizontal, category == "★" ? 13 : 15)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(isSelected ? palette.primaryPillFill : palette.surface)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? Color.clear : palette.hairline, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 3-Column 35mm Canister Shelf

    private func canisterGrid(palette: KomaPalette) -> some View {
        Group {
            if filteredRecipes.isEmpty {
                VStack(spacing: 12) {
                    Text("NO RECIPES IN THIS FILTER")
                        .font(KomaFont.mono(11.5, weight: .medium))
                        .tracking(1.4)
                        .foregroundStyle(palette.inkTertiary)
                    Button {
                        editorPresentation = RecipeEditorPresentation(existingRecipe: nil, isDuplicate: false)
                    } label: {
                        Text("创建自定义配方")
                            .font(KomaFont.sans(13, weight: .semibold))
                            .foregroundStyle(palette.primaryPillText)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(palette.primaryPillFill))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
            } else {
                LazyVGrid(columns: columns, spacing: 24) {
                    ForEach(filteredRecipes) { recipe in
                        canisterCard(recipe: recipe, palette: palette)
                    }
                }
            }
        }
    }

    private func canisterCard(recipe: FilmRecipe, palette: KomaPalette) -> some View {
        let isSelected = recipe.id == appState.activeRecipeID

        return ZStack(alignment: .topTrailing) {
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                appState.selectRecipe(recipe)
                appState.showToast("已装卷 · \(recipe.name)")
            } label: {
                VStack(spacing: 10) {
                    FilmCanisterView(
                        recipe: recipe,
                        height: 94,
                        showFavoriteStar: false,
                        showShadow: true,
                        isSelected: isSelected
                    )

                    VStack(spacing: 2.5) {
                        HStack(spacing: 4) {
                            if isSelected {
                                Circle()
                                    .fill(palette.amberAccent)
                                    .frame(width: 5, height: 5)
                            }
                            Text(recipe.name)
                                .font(KomaFont.sans(13.5, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                        }

                        Text(recipe.filmBase)
                            .font(KomaFont.sans(11, weight: .regular))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Directly tappable favorite star right on each canister card
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                appState.toggleFavoriteRecipe(id: recipe.id)
            } label: {
                Image(systemName: recipe.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(recipe.isFavorite ? palette.amberAccent : palette.inkTertiary.opacity(0.45))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 2, y: -2)
            .accessibilityLabel(recipe.isFavorite ? "取消收藏 \(recipe.name)" : "收藏 \(recipe.name)")
        }
        .contextMenu {
            Button {
                appState.selectRecipe(recipe)
                appState.selectedTab = .shoot
            } label: {
                Label("装卷并拍摄", systemImage: "camera")
            }

            Button {
                appState.toggleFavoriteRecipe(id: recipe.id)
            } label: {
                Label(recipe.isFavorite ? "取消收藏" : "收藏配方", systemImage: recipe.isFavorite ? "star.slash" : "star")
            }

            if recipe.isBuiltIn {
                Button {
                    editorPresentation = RecipeEditorPresentation(existingRecipe: recipe, isDuplicate: true)
                } label: {
                    Label("复制并自定义", systemImage: "doc.on.doc")
                }
            } else {
                Button {
                    editorPresentation = RecipeEditorPresentation(existingRecipe: recipe, isDuplicate: false)
                } label: {
                    Label("编辑配方", systemImage: "slider.horizontal.3")
                }

                Button {
                    editorPresentation = RecipeEditorPresentation(existingRecipe: recipe, isDuplicate: true)
                } label: {
                    Label("复制并自定义", systemImage: "doc.on.doc")
                }

                Button(role: .destructive) {
                    appState.deleteCustomRecipe(id: recipe.id)
                } label: {
                    Label("删除配方", systemImage: "trash")
                }
            }
        }
    }

    private func handleLUTImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let savedLUTName = try appState.importCubeLUT(from: url)
                let baseName = url.deletingPathExtension().lastPathComponent
                let cleanTitle = baseName.isEmpty ? "Custom LUT" : String(baseName.prefix(16))
                let shortCode = String(cleanTitle.replacingOccurrences(of: " ", with: "").prefix(2)).uppercased()

                let newRecipe = FilmRecipe(
                    slug: "lut-\(UUID().uuidString.prefix(8))",
                    name: cleanTitle,
                    shortCode: shortCode.isEmpty ? "LT" : shortCode,
                    filmBase: "3D LUT",
                    isoLabel: "LUT",
                    exposures: 36,
                    isFavorite: true,
                    isBuiltIn: false,
                    canister: CanisterPalette(
                        bodyPrimaryHex: "#2F3640",
                        bodySecondaryHex: "#F1EFEA",
                        accentHex: "#C69536",
                        labelTextHex: "#1E2226",
                        stripeStyle: .classicBand
                    ),
                    parameters: RecipeParameters(
                        grainAmount: 0.10,
                        vignetteIntensity: 0.08,
                        lutFileName: savedLUTName,
                        lutIntensity: 1.0
                    )
                )
                appState.saveCustomRecipe(newRecipe)
            } catch {
                appState.showToast("LUT 解析失败：\(error.localizedDescription)")
            }

        case .failure(let error):
            appState.showToast("导入取消：\(error.localizedDescription)")
        }
    }
}
