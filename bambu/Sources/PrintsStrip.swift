import SwiftUI
import UIKit

/// A page of the Prints tab: one of its own, or a folder.
enum PrintsPage: Hashable {
    case list, all, printed
    case folder(UUID)
}

/// Now Feed+'s strip of round tabs, for what comes next, everything, what is printed, and each folder.
/// The one shown grows; a ring around a folder fills up as its parts are printed.
struct PrintsStrip<FolderMenu: View>: View {
    @ObservedObject var library: PrintLibrary
    let page: PrintsPage
    let color: Color
    let onPick: (PrintsPage) -> Void
    let onNewFolder: () -> Void
    @ViewBuilder let menu: (PrintFolder) -> FolderMenu
    @Environment(\.printLANAccent) private var accent

    private let side: CGFloat = 46

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 4) {
                    tab(.list, "Up next", count: library.listed.count) { glyph("list.number", .list) }
                    tab(.all, "All parts") { glyph("square.grid.2x2.fill", .all) }
                    tab(.printed, "Printed") { glyph("checkmark", .printed) }
                    if !library.folders.isEmpty {
                        Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: side).padding(.top, 10).padding(.horizontal, 4)
                    }
                    ForEach(library.folders) { folder in
                        let progress = library.progress(of: folder.id)
                        tab(.folder(folder.id), folder.name, detail: progress.total > 0 ? "\(progress.done)/\(progress.total)" : nil,
                            done: progress.total > 0 ? Double(progress.done) / Double(progress.total) : 0) { face(folder) }
                            .contextMenu { menu(folder) }
                    }
                    Button(action: onNewFolder) {
                        VStack(spacing: 5) {
                            Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(accent.fill)
                                .frame(width: side, height: side)
                                .background(Circle().strokeBorder(accent.fill.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                                .padding(.top, 10)
                            Text("New folder").font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(width: 70)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(Bounce())
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .onChange(of: page, initial: true) { _, page in
                withAnimation(.spring(duration: 0.4, bounce: 0.25)) { reader.scrollTo(page, anchor: .center) }
            }
        }
        .background(Color.black)
    }

    private func tab(_ place: PrintsPage, _ name: String, detail: String? = nil, count: Int = 0, done: Double = 0,
                     @ViewBuilder face: () -> some View) -> some View {
        let shown = place == page
        return Button { onPick(place) } label: {
            VStack(spacing: 5) {
                face()
                    .frame(width: side, height: side)
                    .clipShape(Circle())
                    .padding(3)
                    .overlay {
                        Circle().stroke(shown ? accent.fill.opacity(done > 0 ? 0.35 : 1) : .white.opacity(0.1), lineWidth: 2.5)
                        Circle().trim(from: 0, to: done).stroke(shown ? accent.fill : .green, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text("\(count)").font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(.white).contentTransition(.numericText())
                                .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(.red, in: Capsule()).offset(x: 5, y: -4)
                        }
                    }
                    .scaleEffect(shown ? 1.16 : 0.96, anchor: .center)
                    .padding(.top, 7)
                VStack(spacing: 0) {
                    Text(name).font(.caption2.weight(shown ? .bold : .medium)).foregroundStyle(shown ? .white : .secondary).lineLimit(1)
                    if let detail { Text(detail).font(.caption2).monospacedDigit().foregroundStyle(shown ? accent.fill : .secondary) }
                }
            }
            .frame(width: shown ? 84 : 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(Bounce())
        .id(place)
        // Now Feed+'s growing tab, past its size and back.
        .animation(.spring(duration: 0.38, bounce: 0.45), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name, count > 0 ? "\(count)" : nil, detail.map { "\($0) printed" }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(shown ? [.isButton, .isSelected] : .isButton)
    }

    private func glyph(_ name: String, _ place: PrintsPage) -> some View {
        Image(systemName: name).font(.title3.weight(.semibold))
            .foregroundStyle(place == page ? accent.onFill : .white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(place == page ? accent.fill : PrintLANTheme.surface)
    }

    /// Its first part, for a folder of parts.
    private func face(_ folder: PrintFolder) -> some View {
        ZStack {
            PrintLANTheme.surface
            if let model = library.models.first(where: { $0.folder == folder.id && $0.drawn == true }) {
                PartImage(model: model, color: color, side: side)
            } else {
                Image(systemName: "folder.fill").font(.title3).foregroundStyle(.white)
            }
        }
    }
}

/// A button that gives a little under the finger and springs back.
struct Bounce: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.5), value: configuration.isPressed)
    }
}

/// A swipe to the side over a page's list, which scrolls up and down as ever. What scrolls sideways
/// itself, as a row of chips does, keeps its own swipes.
struct SideSwipe: UIGestureRecognizerRepresentable {
    let onMove: (CGFloat) -> Void
    /// How far, and how fast it was let go.
    let onEnd: (CGFloat, CGFloat) -> Void

    final class Judge: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let speed = pan.velocity(in: view)
            guard abs(speed.x) > abs(speed.y) * 1.6 else { return false }
            var touched = view.hitTest(pan.location(in: view), with: nil)
            while let part = touched, part !== view {
                if let scroll = part as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                touched = part.superview
            }
            return true
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Judge { Judge() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let far = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: onMove(far)
        case .ended: onEnd(far, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }
}

/// Gives a print, a part or a folder its name.
struct NameSheet: View {
    let title: String
    let name: String
    let onSave: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                HStack {
                    TextField("Name", text: $text).focused($focused).submitLabel(.done).onSubmit(save)
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Clear the name")
                    }
                }
                .frame(minHeight: 44)
                .listRowBackground(PrintLANTheme.surface)
            }
            .scrollDisabled(true)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(clean.isEmpty) }
            }
        }
        .presentationDetents([.height(190)])
        .onAppear {
            text = name
            focused = true
        }
    }

    private func save() {
        guard !clean.isEmpty else { return }
        onSave(clean)
        dismiss()
    }
}
