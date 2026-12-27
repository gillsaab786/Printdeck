import Foundation
import SwiftUI

extension EnvironmentValues {
    /// Takes a sliced plate (.gcode.3mf), in a folder of its own that goes with it, and its
    /// name, to a Bambu Lab printer on the local network. Set by the app's root.
    @Entry public var printOnBambu: (@MainActor (URL, String) -> Void)? = nil
}
