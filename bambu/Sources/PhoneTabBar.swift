import SwiftUI
import UIKit

/// Now Feed+'s tab bar: a floating pill of frosted glass, with the tab one is on in a small pane
/// of its own. The page runs on under it.
public struct PhoneTabBar: View {
    public struct Item: Identifiable {
        public let id: Int
        let title: String
        let icon: String
        let badge: Int

        public init(id: Int, title: String, icon: String, badge: Int = 0) {
            self.id = id
            self.title = title
            self.icon = icon
            self.badge = badge
        }
    }

    /// The room a page leaves free at its end for the bar.
    public static let height: CGFloat = 68

    private let items: [Item]
    private let selected: Int
    private let onSelect: (Int) -> Void
    @AppStorage(PrintLANAccent.key) private var accent: PrintLANAccent = .cyanogen
    @AppStorage(PrintUpdates.clearKey) private var clear = 0.4
    @State private var typing = false
    @State private var belowScreen: CGFloat = 0

    public init(items: [Item], selected: Int, onSelect: @escaping (Int) -> Void) {
        self.items = items
        self.selected = selected
        self.onSelect = onSelect
    }

    public var body: some View {
        Group {
            // The keyboard needs the room, and would push the tabs up with it.
            if typing {
                Color.clear.frame(height: 0)
            } else {
                bar
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    private var bar: some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        return HStack(spacing: 0) {
            ForEach(items) { item in
                let shown = item.id == selected
                Button { onSelect(item.id) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .symbolVariant(shown ? .fill : .none)
                            .font(.system(size: 21, weight: .medium))
                            .frame(height: 25)
                            .overlay(alignment: .topTrailing) {
                                if item.badge > 0 {
                                    Text(item.badge > 99 ? "99+" : "\(item.badge)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .frame(minWidth: 16, minHeight: 16)
                                        .background(Color(red: 1, green: 0x45 / 255, blue: 0x3A / 255), in: Capsule())
                                        .fixedSize()
                                        .offset(x: 9, y: -4)
                                        .accessibilityLabel("\(item.badge) to print")
                                }
                            }
                        Text(item.title)
                            .font(.system(size: 11, weight: shown ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(shown ? accent.tint : Color.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(.white.opacity(shown ? 0.09 : 0))
                            .strokeBorder(.white.opacity(shown ? 0.10 : 0), lineWidth: 0.6)
                    }
                    .padding(5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(shown ? [.isSelected] : [])
            }
        }
        .frame(height: 60)
        .background {
            // One even shade over the blur: no gradient.
            shape.fill(.ultraThinMaterial)
            shape.fill(Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255).opacity(0.85 - clear * 0.6))
        }
        .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.6) }
        .clipShape(shape)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        // Into the room around the home indicator, as the iPhone's own bars go.
        .offset(y: belowScreen > 0 ? belowScreen * 0.4 : 0)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { belowScreen = $0 }
        .animation(.easeOut(duration: 0.22), value: selected)
        .sensoryFeedback(.selection, trigger: selected)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }
}
