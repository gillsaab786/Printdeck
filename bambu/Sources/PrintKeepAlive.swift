import AVFoundation
import Combine
import CoreLocation
import Foundation
import UIKit

/// Keeps the app running behind other apps while a print runs, the way Now Feed+ does:
/// silent audio that mixes with your music, started only when the app leaves the screen,
/// and rough location updates as a second way for when another app takes over the sound.
@MainActor
final class PrintKeepAlive: NSObject, ObservableObject {
    static let enabledKey = "printDeckKeepAlive"
    static let locationKey = "printDeckKeepAliveLocation"
    static let saverKey = "printDeckKeepAliveSaver"

    /// One line for the settings.
    @Published private(set) var state = "Off until a print runs"

    private var printing = false
    private var background = false
    private var pausedForBattery = false
    private var problem: String?
    private var lastReport = Date()
    private var player: AVAudioPlayer?
    private var location: CLLocationManager?
    private var minute: Timer?
    private var observing = false

    private static func flag(_ key: String, _ standard: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? standard
    }

    // MARK: What the hub tells

    /// Each report of the printer; nil without a printer.
    func report(printing: Bool) {
        lastReport = Date()
        guard printing != self.printing else { return }
        self.printing = printing
        settle()
    }

    func lifecycle(background: Bool) {
        self.background = background
        if !background { pausedForBattery = false }
        settle()
    }

    /// A setting changed, or something else did: start and stop what should run now.
    func settle() {
        observe()
        let wanted = printing && Self.flag(Self.enabledKey, true) && !pausedForBattery
        // On the screen the app runs anyway, so the sound is not needed.
        if wanted && background { startAudio() } else { stopAudio() }
        // Location starts while the app is on the screen; iOS lets it carry on from there.
        if wanted && Self.flag(Self.locationKey, false) { startLocation() } else { stopLocation() }
        if wanted, minute == nil {
            minute = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.everyMinute() }
            }
        } else if !wanted {
            minute?.invalidate()
            minute = nil
        }
        describe()
    }

    private func everyMinute() {
        guard background else { return }
        // The printer was switched off or is out of reach: no use in staying awake for it.
        if Date().timeIntervalSince(lastReport) > 1800 {
            printing = false
            settle()
            return
        }
        guard Self.flag(Self.saverKey, true) else { return }
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let charging = device.batteryState == .charging || device.batteryState == .full
        let low = device.batteryLevel >= 0 && device.batteryLevel < 0.2 && !charging
        if low || (ProcessInfo.processInfo.isLowPowerModeEnabled && !charging) {
            // The countdown and the finish reminder go on without the app.
            pausedForBattery = true
            settle()
        }
    }

    private func describe() {
        let audio = player?.isPlaying == true
        let next: String
        if !Self.flag(Self.enabledKey, true) {
            next = "Off"
        } else if pausedForBattery {
            next = "Paused for the battery. Open the app to carry on."
        } else if let problem {
            next = problem
        } else if !printing {
            next = "Off until a print runs"
        } else if background {
            next = audio ? (location != nil ? "Running (sound and location)" : "Running") : (location != nil ? "Running (location)" : "Starting…")
        } else {
            next = "On. Runs when you leave the app."
        }
        if next != state { state = next }
    }

    // MARK: Silent audio

    private func startAudio() {
        if player?.isPlaying == true { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try self.player ?? AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.volume = 0
            player.play()
            self.player = player
            problem = nil
        } catch {
            player = nil
            if location == nil { problem = "iOS stopped the background updates. Open the app to start again." }
        }
    }

    private func stopAudio() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func observe() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
            // A call or Siri finished: carry on, a second later as iOS wants it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { self?.settle() }
            }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.player = nil
                self?.settle()
            }
        }
    }

    /// One second of 8 kHz, 16-bit mono silence as a WAV file.
    private static let silence: Data = {
        let rate: UInt32 = 8000
        let bytes = rate * 2
        var wav = Data()
        func add(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        func add16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: "RIFF".utf8)
        add(36 + bytes)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        add(16)
        add16(1)
        add16(1)
        add(rate)
        add(rate * 2)
        add16(2)
        add16(16)
        wav.append(contentsOf: "data".utf8)
        add(bytes)
        wav.append(Data(count: Int(bytes)))
        return wav
    }()

    // MARK: Location

    /// Wi-Fi and cell towers (about 3 km), not GPS. The positions are neither used nor kept.
    private func startLocation() {
        guard location == nil else { return }
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = 300
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .other
        manager.showsBackgroundLocationIndicator = false
        location = manager
        follow()
    }

    private func follow() {
        guard let location else { return }
        switch location.authorizationStatus {
        case .denied, .restricted:
            problem = "Location is off for PrintDeck (iPhone Settings › PrintDeck › Location)."
        case .notDetermined:
            location.requestAlwaysAuthorization()
        default:
            problem = nil
            location.allowsBackgroundLocationUpdates = true
            location.startUpdatingLocation()
        }
        describe()
    }

    private func stopLocation() {
        guard let manager = location else { return }
        manager.stopUpdatingLocation()
        manager.delegate = nil
        location = nil
        if problem?.hasPrefix("Location") == true { problem = nil }
    }
}

extension PrintKeepAlive: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.follow() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
