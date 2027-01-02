import SwiftUI

/// What the next print is sliced with: the selected filaments, and whether its parts print at once.
public struct PlateSetup: Hashable, Sendable {
    public struct Filament: Hashable, Sendable {
        public var name: String
        /// "#RRGGBB"
        public var color: String

        public init(name: String, color: String) {
            self.name = name
            self.color = color
        }
    }

    public var filaments: [Filament]
    public var byObject: Bool

    public init(filaments: [Filament], byObject: Bool) {
        self.filaments = filaments
        self.byObject = byObject
    }

    static func order(byObject: Bool) -> String {
        byObject ? "One object at a time" : "Layer by layer, all parts at once"
    }
}

/// The filament and the print order, as Prints and the sliced preview show them.
public struct PlateSetupRow: View {
    private let setup: PlateSetup
    private let onChange: (() -> Void)?

    public init(_ setup: PlateSetup, onChange: (() -> Void)? = nil) {
        self.setup = setup
        self.onChange = onChange
    }

    public var body: some View {
        if let onChange {
            Button(action: onChange) { row }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Prepare to change it")
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            HStack(spacing: -8) {
                ForEach(Array(setup.filaments.prefix(3).enumerated()), id: \.offset) { _, filament in
                    Circle().fill(Self.color(filament.color) ?? .gray)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                        .frame(width: 22, height: 22)
                }
            }
            .frame(minWidth: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(names).foregroundStyle(.white).lineLimit(2)
                HStack(spacing: 5) {
                    Image(systemName: setup.byObject ? "square.on.square.dashed" : "square.3.layers.3d")
                    Text(PlateSetup.order(byObject: setup.byObject))
                }
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if onChange != nil { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Filament \(names). \(PlateSetup.order(byObject: setup.byObject))")
    }

    private var names: String {
        let names = setup.filaments.map { PrintSettings.short($0.name) }
        return names.isEmpty ? "No filament selected" : names.count > 2 ? "\(names[0]) and \(names.count - 1) more" : names.joined(separator: " + ")
    }

    static func color(_ hex: String) -> Color? {
        guard let value = UInt32(hex.drop { $0 == "#" }.prefix(6), radix: 16), !hex.isEmpty else { return nil }
        return Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}
