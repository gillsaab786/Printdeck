import CoreDesignSystem
import CoreModel
import Foundation
import SwiftUI

/// Print settings under a name of one's own, which one tap puts back: the process preset saved
/// with it, the filaments and the plate type.
struct PrintRecipe: Codable, Identifiable, Hashable {
    var name: String
    var printer: String
    var process: String
    var filaments: [String]
    var bed: String

    var id: String { printer + "/" + name }

    /// The backup carries it too (bambu/Sources/PrinterBackup.swift).
    static let key = "printDeckRecipes"

    static func decode(_ text: String) -> [PrintRecipe] {
        (try? JSONDecoder().decode([PrintRecipe].self, from: Data(text.utf8))) ?? []
    }

    static func encode(_ recipes: [PrintRecipe]) -> String {
        (try? JSONEncoder().encode(recipes)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// What the recipes do, for the row of them. Each tells what went wrong, or nil.
struct RecipeActions {
    var use: @MainActor (PrintRecipe) async -> String? = { _ in nil }
    /// A ready-made one: a process preset of the slicer.
    var choose: @MainActor (String) -> Void = { _ in }
    /// Saves the settings now chosen under a name; the flag allows to save over a recipe.
    var save: @MainActor (String, Bool) async -> Result<PrintRecipe, RecipeProblem> = { _, _ in .failure(RecipeProblem("")) }
}

struct RecipeProblem: Error {
    let text: String
    init(_ text: String) { self.text = text }
}

extension EnvironmentValues {
    @Entry var recipeActions = RecipeActions()
}

/// The recipes over the process preset: the slicer's usual ones, one's own, and a button that adds one.
struct RecipeRow: View {
    let presets: Presets?
    let enabled: Bool
    @AppStorage(PrintRecipe.key) private var stored = ""
    @Environment(\.recipeActions) private var actions
    @Environment(\.orcaTheme) private var theme
    @State private var naming = false
    @State private var name = ""
    @State private var problem: String?
    @State private var working = false

    private static let ready = [("Standard", "0.20mm Standard"), ("Strong", "0.20mm Strength"), ("Fast draft", "0.28mm Extra Draft"), ("Fine", "0.12mm Fine")]

    private var printer: String { presets?.selection.printer.value ?? "" }
    private var process: String { presets?.selection.process.value ?? "" }
    private var own: [PrintRecipe] { PrintRecipe.decode(stored).filter { $0.printer == printer } }
    /// Those the slicer has for this printer.
    private var readyOnes: [(title: String, preset: String)] {
        Self.ready.compactMap { title, start in
            presets?.processes.first { $0.group == .system && $0.name.hasPrefix(start + " @") }.map { (title, $0.name) }
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(own) { recipe in
                    chip(recipe.name, shown: recipe.process == process) { run { await actions.use(recipe) } }
                        .contextMenu {
                            Button { save(recipe.name, over: true) } label: { Label("Save current settings to it", systemImage: "square.and.arrow.down") }
                            Button(role: .destructive) { delete(recipe) } label: { Label("Delete recipe", systemImage: "trash") }
                        }
                }
                ForEach(readyOnes, id: \.preset) { item in
                    chip(item.title, shown: item.preset == process) { actions.choose(item.preset) }
                }
                chip("Save recipe", icon: "plus", shown: false) {
                    name = ""
                    naming = true
                }
            }
        }
        .disabled(!enabled || working || presets == nil)
        .opacity(enabled && presets != nil ? 1 : 0.5)
        .alert("Save recipe", isPresented: $naming) {
            TextField("PETG strong", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { save(name, over: false) }
        } message: {
            Text("Keeps the process settings, filament and plate type you have chosen now. Changes to a filament itself are saved with that filament.")
        }
        // Its own view: two alerts on one view would hide each other.
        .background {
            Color.clear.alert("Recipe", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async -> String?) {
        working = true
        Task { @MainActor in
            problem = await action()
            working = false
        }
    }

    private func save(_ name: String, over: Bool) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        run {
            switch await actions.save(name, over) {
            case .failure(let failure): return failure.text
            case .success(let recipe):
                var recipes = PrintRecipe.decode(stored)
                if let index = recipes.firstIndex(where: { $0.id == recipe.id }) { recipes[index] = recipe } else { recipes.append(recipe) }
                stored = PrintRecipe.encode(recipes)
                return nil
            }
        }
    }

    private func delete(_ recipe: PrintRecipe) {
        stored = PrintRecipe.encode(PrintRecipe.decode(stored).filter { $0.id != recipe.id })
    }

    private func chip(_ title: String, icon: String? = nil, shown: Bool, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.footnote.weight(.semibold)) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(shown ? theme.colors.accent : theme.colors.textSide)
            .padding(.horizontal, 13)
            .frame(minHeight: 38)
            .background((shown ? theme.colors.accent : theme.colors.textSide).opacity(shown ? 0.2 : 0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown ? .isSelected : [])
    }
}
