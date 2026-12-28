import SwiftUI
import UIKit

/// The tabs at the bottom of a phone, in reach of the thumb and each with its name.
public struct PhoneTabBar: View {
    public struct Item: Identifiable {
        public let id: Int
        let title: String
        let icon: String

        public init(id: Int, title: String, icon: String) {
            self.id = id
            self.title = title
            self.icon = icon
        }
    }

    private let items: [Item]
    private let selected: Int
    private let onSelect: (Int) -> Void
    @AppStorage("printLANAccent") private var accent: PrintLANAccent = .cyanogen
    @State private var typing = false

    public init(items: [Item], selected: Int, onSelect: @escaping (Int) -> Void) {
        self.items = items
        self.selected = selected
        self.onSelect = onSelect
    }

    public var body: some View {
        Group {
            // The keyboard needs the room, and would push the tabs up with it.
            if !typing {
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        let shown = item.id == selected
                        Button { onSelect(item.id) } label: {
                            VStack(spacing: 3) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 20, weight: .medium))
                                    .frame(height: 24)
                                Text(item.title)
                                    .font(.system(size: 11, weight: shown ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(shown ? accent.tint : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(shown ? [.isSelected] : [])
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .accessibilityElement(children: .contain)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
}
