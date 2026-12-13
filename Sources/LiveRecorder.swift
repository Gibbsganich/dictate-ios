import AVFoundation
import Observation

/// Aufnahme vom Mikrofon (16 kHz, mono).
/// Fortlaufend: Die Audiodaten gehen laufend an die Apple-Live-Erkennung (SetSampleHandler).
/// Sonst: Die gesamte Aufnahme wird beim Beenden über OnSegment als ein Stück geliefert.
@MainActor
@Observable
final class LiveRecorder {
    private(set) var IsRecording = false
    private(set) var Elapsed: TimeInterval = 0
    private(set) var Level: Double = 0

    /// Wird für jeden fertigen Sprachabschnitt aufgerufen (16 kHz, mono).
    @ObservationIgnored var OnSegment: (([Float]) -> Void)?

    /// Optional: erhält fortlaufend alle Audiodaten (16 kHz, mono) – für die Apple-Live-Erkennung.
    /// Wird außerhalb des Main-Threads aufgerufen.
    func SetSampleHandler(_ Handler: (@Sendable ([Float]) -> Void)?) {
        Capture.OnSamples = Handler
    }

    @ObservationIgnored private let Capture = AudioCapture()
    @ObservationIgnored private var StartDate = Date()
    @ObservationIgnored private var TickTimer: Timer?

    init() {
        Capture.OnLevel = { [weak self] Value in
            Task { @MainActor in self?.Level = Value }
        }
        Capture.OnSegment = { [weak self] Samples in
            Task { @MainActor in self?.OnSegment?(Samples) }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] Note in
            let RawType = Note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            Task { @MainActor in
                // Bei einem Anruf o. Ä. wird die Aufnahme beendet; der bisherige Text bleibt erhalten.
                if AVAudioSession.InterruptionType(rawValue: RawType) == .began { self?.Stop() }
            }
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

        try Capture.Start()
        StartDate = Date()
        Elapsed = 0
        IsRecording = true
        TickTimer?.invalidate()
        TickTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.IsRecording else { return }
                self.Elapsed = Date().timeIntervalSince(self.StartDate)
            }
        }
    }

    /// Aufnahmedauer auf 00:00 zurücksetzen (nur wenn gerade nicht aufgenommen wird).
    func ResetElapsed() {
        guard !IsRecording else { return }
        Elapsed = 0
    }

    func Stop() {
        guard IsRecording else { return }
        IsRecording = false
        TickTimer?.invalidate()
        TickTimer = nil
        Elapsed = Date().timeIntervalSince(StartDate)
        Capture.Stop()   // gibt den letzten Abschnitt noch weiter
        Level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Liest das Mikrofon, wandelt in 16 kHz mono und zerlegt in Sprachabschnitte.
/// Läuft bewusst außerhalb des Main-Threads (Audio-Thread und eigene Warteschlange).
final class AudioCapture: @unchecked Sendable {
    var OnLevel: ((Double) -> Void)?
    var OnSegment: (([Float]) -> Void)?
    var OnSamples: (@Sendable ([Float]) -> Void)?

    private let Engine = AVAudioEngine()
    private let ProcessQueue = DispatchQueue(label: "Dictate.AudioCapture")
    private let TargetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var Converter: AVAudioConverter?
    private var Splitter = RecordingCollector()

    func Start() throws {
        let Input = Engine.inputNode
        let InputFormat = Input.outputFormat(forBus: 0)
        guard InputFormat.sampleRate > 0, InputFormat.channelCount > 0 else {
            throw AppError.Message("Kein Mikrofon verfügbar.")
        }
        Converter = AVAudioConverter(from: InputFormat, to: TargetFormat)
        ProcessQueue.sync { Splitter = RecordingCollector() }

        Input.removeTap(onBus: 0)
        Input.installTap(onBus: 0, bufferSize: 4096, format: InputFormat) { [weak self] Buffer, _ in
            self?.Handle(Buffer)
        }
        Engine.prepare()
        try Engine.start()
    }

    func Stop() {
        Engine.inputNode.removeTap(onBus: 0)
        Engine.stop()
        ProcessQueue.sync {
            if let Last = Splitter.Flush() { Deliver([Last]) }
        }
    }

    private func Handle(_ Buffer: AVAudioPCMBuffer) {
        guard let Converter else { return }
        let Ratio = TargetFormat.sampleRate / Buffer.format.sampleRate
        let Capacity = AVAudioFrameCount(Double(Buffer.frameLength) * Ratio + 64)
        guard let Output = AVAudioPCMBuffer(pcmFormat: TargetFormat, frameCapacity: Capacity) else { return }

        var Supplied = false
        var ConversionError: NSError?
        Converter.convert(to: Output, error: &ConversionError) { _, Status in
            if Supplied {
                Status.pointee = .noDataNow
                return nil
            }
            Supplied = true
            Status.pointee = .haveData
            return Buffer
        }
        guard ConversionError == nil, let Channel = Output.floatChannelData?[0], Output.frameLength > 0 else { return }
        let Samples = Array(UnsafeBufferPointer(start: Channel, count: Int(Output.frameLength)))

        ProcessQueue.async { [weak self] in
            guard let self else { return }
            self.OnSamples?(Samples)
            let Result = self.Splitter.Feed(Samples)
            let Level = Result.Level
            DispatchQueue.main.async { self.OnLevel?(Level) }
            if !Result.Segments.isEmpty { self.Deliver(Result.Segments) }
        }
    }

    private func Deliver(_ Segments: [[Float]]) {
        DispatchQueue.main.async {
            for Segment in Segments { self.OnSegment?(Segment) }
        }
    }
}

/// Sammelt die gesamte Aufnahme und berechnet den Pegel für die Anzeige.
struct RecordingCollector {
    private static let MinSpeechSamples = 16000 / 4    // weniger als 0,25 s hörbare Sprache: Aufnahme verwerfen

    private var Samples: [Float] = []
    private var SpeechSamples = 0
    private var NoiseFloor: Double?

    mutating func Feed(_ NewSamples: [Float]) -> (Segments: [[Float]], Level: Double) {
        Samples.append(contentsOf: NewSamples)

        var Sum: Float = 0
        for Value in NewSamples { Sum += Value * Value }
        let Rms = sqrt(Double(Sum) / Double(max(1, NewSamples.count)))
        let Decibel = 20 * log10(Rms + 1e-9)

        // Grundrauschen mitführen, um echte Sprache von Stille zu unterscheiden
        if let Floor = NoiseFloor {
            NoiseFloor = Decibel < Floor ? Floor * 0.9 + Decibel * 0.1 : Floor + (Decibel - Floor) * 0.01
        } else {
            NoiseFloor = Decibel
        }
        if Decibel > max((NoiseFloor ?? -60) + 10, -55) { SpeechSamples += NewSamples.count }

        let Level = min(1, max(0, (Decibel + 60) / 50))
        return ([], Level)
    }

    /// Liefert die gesamte Aufnahme beim Beenden (nur wenn tatsächlich gesprochen wurde).
    mutating func Flush() -> [Float]? {
        defer {
            Samples = []
            SpeechSamples = 0
        }
        return SpeechSamples >= Self.MinSpeechSamples ? Samples : nil
    }
}
