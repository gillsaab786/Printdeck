import SwiftUI

/// Settings of the Live Activity: how clear its glass is, and why it does not show.
struct PrintActivityOptions: View {
    @ObservedObject var updates: PrintUpdates
    @AppStorage(PrintUpdates.clearKey) private var clear = 0.4

    var body: some View {
        VStack(alignment: .leading) {
            Text("Glass")
            Slider(value: $clear, in: 0...1) {
                Text("Glass")
            } minimumValueLabel: {
                Text("Solid").font(.caption)
            } maximumValueLabel: {
                Text("Clear").font(.caption)
            }
        }
        if let problem = updates.problem {
            Text(problem).font(.footnote).foregroundStyle(.orange)
        }
    }
}

/// Settings of staying open in the background, as in Now Feed+.
struct PrintKeepAliveOptions: View {
    @ObservedObject var keepAlive: PrintKeepAlive
    @AppStorage(PrintKeepAlive.enabledKey) private var enabled = true
    @AppStorage(PrintKeepAlive.locationKey) private var location = false
    @AppStorage(PrintKeepAlive.saverKey) private var saver = true

    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Stay open while printing")
                Text(keepAlive.state).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onChange(of: enabled) { _, _ in keepAlive.settle() }
        if enabled {
            Toggle(isOn: $location) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use location to stay running")
                    Text("For when YouTube or music takes over the sound. Rough location only, never kept.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onChange(of: location) { _, _ in keepAlive.settle() }
            Toggle("Pause under 20% battery or in Low Power Mode", isOn: $saver)
        }
    }
}
