import AVFoundation
import Foundation

/// Keeps the app running behind other apps while a print runs, by playing silence that mixes
/// with whatever else plays. iOS otherwise suspends the app, and the printer's reports with it.
@MainActor
final class PrintKeepAlive {
    static let enabledKey = "printDeckKeepAlive"

    private var player: AVAudioPlayer?
    private var observer: NSObjectProtocol?

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    func set(_ wanted: Bool) {
        if wanted && Self.enabled { start() } else { stop() }
    }

    private func start() {
        if player?.isPlaying == true { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try self.player ?? AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.play()
            self.player = player
        } catch {
            player = nil
            return
        }
        guard observer == nil else { return }
        // A phone call or Siri stops the player; it goes on afterwards.
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
            MainActor.assumeIsolated { self?.resume() }
        }
    }

    private func resume() {
        guard player != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
    }

    private func stop() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Ten seconds of 8 kHz, 16-bit mono silence as a WAV file.
    static let silence: Data = {
        let rate: UInt32 = 8000
        let bytes = rate * 2 * 10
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
}
