import Foundation
import OSLog

public final class RecipeStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let lutDirectory: URL
    private let lock = NSLock()
    private var stateURL: URL { baseDirectory.appending(path: "recipes.json") }

    private struct State: Codable {
        var favorites = Set(FilmRecipe.builtInCatalog.filter(\.isFavorite).map(\.id))
        var custom: [FilmRecipe] = []

        var recipes: [FilmRecipe] {
            (FilmRecipe.builtInCatalog + custom).map { recipe in
                var result = recipe
                result.isFavorite = favorites.contains(recipe.id)
                return result
            }
        }
    }

    public init(baseDirectory: URL? = nil) {
        self.baseDirectory = baseDirectory ?? URL.applicationSupportDirectory.appending(path: "Koma/Recipes")
        lutDirectory = self.baseDirectory.appending(path: "LUTs", directoryHint: .isDirectory)
    }

    public func loadAll() -> [FilmRecipe] {
        lock.withLock {
            do {
                return try read().recipes
            } catch {
                Logger().error("Cannot load recipes: \(error)")
                return FilmRecipe.builtInCatalog
            }
        }
    }

    public func saveCustomRecipe(_ recipe: FilmRecipe) throws {
        try lock.withLock {
            guard !FilmRecipe.builtInCatalog.contains(where: { $0.id == recipe.id }) else {
                throw CocoaError(.fileWriteFileExists)
            }
            var state = try read()
            var custom = recipe
            custom.isBuiltIn = false
            if let index = state.custom.firstIndex(where: { $0.id == recipe.id }) {
                state.custom[index] = custom
            } else {
                state.custom.append(custom)
                if recipe.isFavorite { state.favorites.insert(recipe.id) }
            }
            try write(state)
        }
    }

    public func deleteCustomRecipe(id: UUID) throws {
        try lock.withLock {
            var state = try read()
            guard let index = state.custom.firstIndex(where: { $0.id == id }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            state.custom.remove(at: index)
            state.favorites.remove(id)
            try write(state)
        }
    }

    public func toggleFavorite(id: UUID) throws -> [FilmRecipe] {
        try lock.withLock {
            var state = try read()
            guard state.recipes.contains(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
            if !state.favorites.insert(id).inserted { state.favorites.remove(id) }
            try write(state)
            return state.recipes
        }
    }

    public func importLUT(from sourceURL: URL) throws -> String {
        _ = try CubeLUTParser.parse(url: sourceURL)
        try FileManager.default.createDirectory(at: lutDirectory, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".cube"
        try FileManager.default.copyItem(at: sourceURL, to: lutURL(for: name))
        return name
    }

    public func lutURL(for fileName: String) -> URL {
        lutDirectory.appendingPathComponent(fileName)
    }

    private func read() throws -> State {
        do {
            return try JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL))
        } catch CocoaError.fileReadNoSuchFile {
            return State()
        }
    }

    private func write(_ state: State) throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }
}
