import AVFoundation
import Observation

/// Nimmt Sprache als AAC-Datei (16 kHz, mono) auf. Läuft dank Hintergrund-Audio auch bei gesperrtem Bildschirm weiter.
@MainActor
@Observable
final class RecorderService {
    enum PhaseKind {
        case Idle
        case Recording
        case Paused
    }

    private(set) var Phase: PhaseKind = .Idle
    private(set) var Elapsed: TimeInterval = 0
    private(set) var Level: Double = 0

    @ObservationIgnored private var Recorder: AVAudioRecorder?
    @ObservationIgnored private var TickTimer: Timer?
    @ObservationIgnored private var CurrentUrl: URL?

    init() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] Note in
            let RawType = Note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            Task { @MainActor in self?.HandleInterruption(RawType) }
        }
    }

    func Start() async throws {
        let Granted = await AVAudioApplication.requestRecordPermission()
        guard Granted else {
            throw AppError.Message("Kein Zugriff auf das Mikrofon. Bitte in den iOS-Einstellungen unter Datenschutz → Mikrofon erlauben.")
        }

        let Session = AVAudioSession.sharedInstance()
        try Session.setCategory(.record, mode: .default)
        try Session.setActive(true)

        let Url = PendingStore.NewRecordingUrl()
        let RecordSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        let NewRecorder = try AVAudioRecorder(url: Url, settings: RecordSettings)
        NewRecorder.isMeteringEnabled = true
        guard NewRecorder.record() else {
            throw AppError.Message("Die Aufnahme konnte nicht gestartet werden.")
        }

        Recorder = NewRecorder
        CurrentUrl = Url
        Elapsed = 0
        Phase = .Recording
        StartTimer()
    }

    func TogglePause() {
        guard let Recorder else { return }
        switch Phase {
        case .Recording:
            Recorder.pause()
            Phase = .Paused
            Level = 0
        case .Paused:
            if Recorder.record() { Phase = .Recording }
        case .Idle:
            break
        }
    }

    /// Beendet die Aufnahme und liefert die Datei zurück.
    func Stop() -> URL? {
        guard let Recorder else { return nil }
        Elapsed = Recorder.currentTime
        Recorder.stop()
        TickTimer?.invalidate()
        TickTimer = nil
        self.Recorder = nil
        Phase = .Idle
        Level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let Url = CurrentUrl
        CurrentUrl = nil
        return Url
    }

    private func StartTimer() {
        TickTimer?.invalidate()
        TickTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.Tick() }
        }
    }

    private func Tick() {
        guard let Recorder else { return }
        if Phase == .Recording {
            Elapsed = Recorder.currentTime
            Recorder.updateMeters()
            let Decibel = Double(Recorder.averagePower(forChannel: 0))
            Level = min(1, max(0, (Decibel + 50) / 50))
        }
    }

    private func HandleInterruption(_ RawType: UInt) {
        // Bei einem Anruf o. Ä. pausiert iOS die Aufnahme automatisch.
        if AVAudioSession.InterruptionType(rawValue: RawType) == .began, Phase == .Recording {
            Phase = .Paused
            Level = 0
        }
    }
}
