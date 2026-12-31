import Foundation
import SwiftUI

extension EnvironmentValues {
    /// Takes a sliced plate (.gcode.3mf), in a folder of its own that goes with it, and its
    /// name, to a Bambu Lab printer on the local network. Set by the app's root.
    @Entry public var printOnBambu: (@MainActor (URL, String) -> Void)? = nil

    /// Puts it on the printer's SD card, to be started on the printer; the file as for printOnBambu.
    @Entry public var sendToCard: (@MainActor (URL, String) -> Void)? = nil

    /// Keeps a sliced plate for PrintDeck's queue. Tells what went wrong, or nil.
    @Entry public var savePrint: (@MainActor (URL, String) async -> String?)? = nil

    /// PrintDeck: the filament and print order, shown over the print buttons.
    @Entry public var plateSetupRow: AnyView? = nil
}
