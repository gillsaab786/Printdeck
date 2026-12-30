// Shared pieces of Madake Slicer's app shell (AGPL-3.0, github.com/vandalon/madake-slicer)
// that the printer screens use, without its own slicer pages.

import Foundation
import SwiftUI
import UIKit

struct PrintStartOptionsFields: View {
    @Binding var options: PrinterStartOptions

    var body: some View {
        Toggle(L("Bouwplaat nivelleren"), isOn: $options.bedLeveling)
        Toggle(L("Flowkalibratie"), isOn: $options.flowCalibration)
        Toggle(L("Trillingskalibratie"), isOn: $options.vibrationCalibration)
        Toggle(L("Laaginspectie"), isOn: $options.layerInspection)
        Toggle("Timelapse", isOn: $options.timelapse)
    }
}

/// Now Feed+'s accent colours, in its order.
enum PrintLANAccent: String, CaseIterable, Identifiable {
    case teal, sunset, tan, blue, indigo, purple, red, darkRed, orange, yellow, green, mint, cyan, cyanogen, sky

    var id: String { rawValue }

    static let key = "printLANAccent"
    /// The colour alone, which the slicer's pages read (OrcinusTheme).
    static let hexKey = "printDeckAccentHex"

    /// The chosen one, for the Live Activity.
    static var current: PrintLANAccent {
        UserDefaults.standard.string(forKey: key).flatMap(PrintLANAccent.init(rawValue:)) ?? .cyanogen
    }

    private var value: UInt32 {
        switch self {
        case .teal: 0x2EE6A6
        case .sunset: 0xFF6A3D
        case .tan: 0xD2A06E
        case .blue: 0x0A84FF
        case .indigo: 0x5E5CE6
        case .purple: 0xBF5AF2
        case .red: 0xFF453A
        case .darkRed: 0xB01220
        case .orange: 0xFF9F0A
        case .yellow: 0xFFD60A
        case .green: 0x30D158
        case .mint: 0x63E6E2
        case .cyan: 0x40C8E0
        case .cyanogen: 0x00D4F5
        case .sky: 0x64D2FF
        }
    }

    var rgb: (red: UInt8, green: UInt8, blue: UInt8) {
        (UInt8((value >> 16) & 255), UInt8((value >> 8) & 255), UInt8(value & 255))
    }

    var hex: String { String(format: "#%06X", value) }
    var name: String { self == .darkRed ? "Dark Red" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    private var parts: (red: Double, green: Double, blue: Double) {
        (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }

    var fill: Color { Color(red: parts.red, green: parts.green, blue: parts.blue) }
    /// The app is dark throughout, so text takes the accent as it is.
    var tint: Color { fill }
    /// Text on a button of this colour.
    var onFill: Color { 0.3 * parts.red + 0.59 * parts.green + 0.11 * parts.blue > 0.5 ? .black : .white }
}

private struct PrintLANAccentKey: EnvironmentKey {
    static let defaultValue = PrintLANAccent.cyanogen
}

extension EnvironmentValues {
    var printLANAccent: PrintLANAccent {
        get { self[PrintLANAccentKey.self] }
        set { self[PrintLANAccentKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// How high the phone's floating tab bar stands over the pages; 0 without one.
    @Entry public var tabBarRoom: CGFloat = 0
}

private struct TabRoom: ViewModifier {
    @Environment(\.tabBarRoom) private var room

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: room).allowsHitTesting(false) }
    }
}

extension View {
    /// Keeps a page's end, and a bar at it, clear of the tab bar. Each page of a navigation stack
    /// needs its own: the stack passes no room of the views around it on to them.
    func printDeckTabRoom() -> some View { modifier(TabRoom()) }

    /// A page of Now Feed+'s kind: black, with cards of one even shade.
    func printDeckPage() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.black)
            .environment(\.defaultMinListRowHeight, 50)
    }
}

enum PrintLANTheme {
    static let actionText = Color(white: 0.10)
    static let canvas = adaptive(light: UIColor(white: 0.97, alpha: 1),
                                 dark: .black)
    static let surface = adaptive(light: UIColor(white: 0.92, alpha: 1),
                                   dark: UIColor(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255, alpha: 1))
    static let status = adaptive(light: UIColor(red: 0.25, green: 0.39, blue: 0.24, alpha: 1),
                                  dark: UIColor(red: 0.66, green: 0.78, blue: 0.58, alpha: 1))

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
    }
}

extension View {
    @ViewBuilder
    func printLANGlassControls() -> some View {
        if #available(iOS 26, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func printLANGlassSurface<S: Shape>(in shape: S, interactive: Bool = false,
                                      tint: Color? = nil, fallback: Color) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.background(fallback, in: shape)
        }
    }
}

struct PrintLANPrimaryButton: ButtonStyle {
    @Environment(\.printLANAccent) private var accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
            .padding(.vertical, 3)
            .foregroundStyle(accent.onFill)
            .background(accent.fill.opacity(isEnabled ? (configuration.isPressed ? 0.76 : 1) : 0.45),
                        in: RoundedRectangle(cornerRadius: 12))
    }
}

