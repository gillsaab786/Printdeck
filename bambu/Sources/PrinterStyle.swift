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

enum PrintLANAccent: String, CaseIterable, Identifiable {
    case cyanogen, iceBlue, mint, lavender, silver, orange

    var id: String { rawValue }

    /// The chosen one, for the Live Activity.
    static var current: PrintLANAccent {
        UserDefaults.standard.string(forKey: "printLANAccent").flatMap(PrintLANAccent.init(rawValue:)) ?? .cyanogen
    }

    var hex: String { String(format: "#%02X%02X%02X", rgb.red, rgb.green, rgb.blue) }

    var name: String {
        switch self {
        case .cyanogen: "Cyanogen"
        case .iceBlue: L("IJsblauw")
        case .mint: L("Mint")
        case .lavender: L("Lavendel")
        case .silver: L("Zilver")
        case .orange: L("Oranje")
        }
    }

    var rgb: (red: UInt8, green: UInt8, blue: UInt8) {
        switch self {
        case .cyanogen: (0, 212, 245)
        case .iceBlue: (112, 191, 255)
        case .mint: (89, 217, 192)
        case .lavender: (183, 161, 255)
        case .silver: (210, 216, 224)
        case .orange: (255, 135, 43)
        }
    }

    var fill: Color {
        let color = rgb
        return Color(red: Double(color.red) / 255, green: Double(color.green) / 255,
                     blue: Double(color.blue) / 255)
    }

    var tint: Color {
        let light: UIColor
        switch self {
        case .cyanogen: light = UIColor(red: 0.00, green: 0.38, blue: 0.46, alpha: 1)
        case .iceBlue: light = UIColor(red: 0.10, green: 0.35, blue: 0.58, alpha: 1)
        case .mint: light = UIColor(red: 0.04, green: 0.40, blue: 0.32, alpha: 1)
        case .lavender: light = UIColor(red: 0.36, green: 0.25, blue: 0.62, alpha: 1)
        case .silver: light = UIColor(red: 0.32, green: 0.36, blue: 0.41, alpha: 1)
        case .orange: light = UIColor(red: 0.60, green: 0.22, blue: 0.04, alpha: 1)
        }
        let dark = UIColor(fill)
        return Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
    }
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

enum PrintLANTheme {
    static let actionText = Color(white: 0.10)
    static let canvas = adaptive(light: UIColor(white: 0.97, alpha: 1),
                                 dark: UIColor(white: 0.095, alpha: 1))
    static let surface = adaptive(light: UIColor(white: 0.92, alpha: 1),
                                   dark: UIColor(white: 0.16, alpha: 1))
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
            .foregroundStyle(PrintLANTheme.actionText)
            .background(accent.fill.opacity(isEnabled ? (configuration.isPressed ? 0.76 : 1) : 0.45),
                        in: RoundedRectangle(cornerRadius: 12))
    }
}

