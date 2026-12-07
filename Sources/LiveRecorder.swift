import AVFoundation
import Observation

/// Aufnahme mit fortlaufender Zerlegung in Sprachabschnitte.
/// Nach einer Sprechpause (Standard 0,8 s) wird der bisherige Abschnitt sofort zur Erkennung weitergegeben,
/// während die Aufnahme weiterläuft.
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

    func Start(SilenceSeconds: Double, SplitOnPauses: Bool) async throws {
        let Granted = await AVAudioApplication.requestRecordPermission()
        guard Granted else {
            throw AppError.Message("Kein Zugriff auf das Mikrofon. Bitte in den iOS-Einstellungen unter Datenschutz → Mikrofon erlauben.")
        }
        let Session = AVAudioSession.sharedInstance()
        try Session.setCategory(.record, mode: .default)
        try Session.setActive(true)

        try Capture.Start(SilenceSeconds: SilenceSeconds, SplitOnPauses: SplitOnPauses)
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
    private var Splitter = SpeechSplitter()

    func Start(SilenceSeconds: Double, SplitOnPauses: Bool) throws {
        let Input = Engine.inputNode
        let InputFormat = Input.outputFormat(forBus: 0)
        guard InputFormat.sampleRate > 0, InputFormat.channelCount > 0 else {
            throw AppError.Message("Kein Mikrofon verfügbar.")
        }
        Converter = AVAudioConverter(from: InputFormat, to: TargetFormat)
        ProcessQueue.sync { Splitter = SpeechSplitter(SilenceSeconds: SilenceSeconds, SplitOnPauses: SplitOnPauses) }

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

/// Einfache Sprachpausen-Erkennung über die Lautstärke mit mitlaufendem Grundrauschen.
struct SpeechSplitter {
    private static let SampleRate = 16000
    private static let FrameSize = 480                    // 30 ms
    private static let PreRollSamples = 16000 * 3 / 10    // 0,3 s vor Sprachbeginn mitnehmen
    private static let MinSpeechSamples = 16000 / 4       // kürzer als 0,25 s Sprache wird verworfen
    private static let MaxSegmentSamples = 16000 * 28     // spätestens nach 28 s trennen (Whisper-Fenster 30 s)

    private let SilenceLimit: Int
    private let SplitOnPauses: Bool
    private var Remainder: [Float] = []
    private var PreRoll: [Float] = []
    private var Current: [Float] = []
    private var InSpeech = false
    private var SilenceSamples = 0
    private var SpeechSamples = 0
    private var NoiseFloor: Double?

    /// SplitOnPauses = false: keine Zerlegung, die ganze Aufnahme wird beim Beenden als ein Abschnitt geliefert.
    init(SilenceSeconds: Double = 0.8, SplitOnPauses: Bool = true) {
        SilenceLimit = Int(SilenceSeconds * Double(Self.SampleRate))
        self.SplitOnPauses = SplitOnPauses
    }

    mutating func Feed(_ Samples: [Float]) -> (Segments: [[Float]], Level: Double) {
        var Segments: [[Float]] = []
        var LastDecibel = -90.0
        Remainder.append(contentsOf: Samples)

        var Offset = 0
        while Remainder.count - Offset >= Self.FrameSize {
            let Frame = Array(Remainder[Offset..<(Offset + Self.FrameSize)])
            Offset += Self.FrameSize

            var Sum: Float = 0
            for Value in Frame { Sum += Value * Value }
            let Rms = sqrt(Double(Sum) / Double(Frame.count))
            let Decibel = 20 * log10(Rms + 1e-9)
            LastDecibel = Decibel

            // Grundrauschen: fällt schnell, steigt langsam
            if let Floor = NoiseFloor {
                NoiseFloor = Decibel < Floor ? Floor * 0.9 + Decibel * 0.1 : Floor + (Decibel - Floor) * 0.002
            } else {
                NoiseFloor = Decibel
            }
            let Threshold = max((NoiseFloor ?? -60) + 10, -55)
            let IsVoice = Decibel > Threshold

            if !SplitOnPauses {
                // Gesamte Aufnahme sammeln
                Current.append(contentsOf: Frame)
                if IsVoice { SpeechSamples += Frame.count }
                InSpeech = true
            } else if !InSpeech {
                PreRoll.append(contentsOf: Frame)
                if PreRoll.count > Self.PreRollSamples { PreRoll.removeFirst(PreRoll.count - Self.PreRollSamples) }
                if IsVoice {
                    InSpeech = true
                    Current = PreRoll
                    PreRoll = []
                    SilenceSamples = 0
                    SpeechSamples = Frame.count
                }
            } else {
                Current.append(contentsOf: Frame)
                if IsVoice {
                    SilenceSamples = 0
                    SpeechSamples += Frame.count
                } else {
                    SilenceSamples += Frame.count
                }
                if SilenceSamples >= SilenceLimit {
                    if SpeechSamples >= Self.MinSpeechSamples { Segments.append(Current) }
                    InSpeech = false
                    Current = []
                    SilenceSamples = 0
                    SpeechSamples = 0
                } else if Current.count >= Self.MaxSegmentSamples {
                    Segments.append(Current)
                    Current = []
                    SpeechSamples = 0
                }
            }
        }
        Remainder.removeFirst(Offset)

        let Level = min(1, max(0, (LastDecibel + 60) / 50))
        return (Segments, Level)
    }

    /// Liefert den noch offenen Abschnitt beim Beenden der Aufnahme.
    mutating func Flush() -> [Float]? {
        defer {
            Current = []
            InSpeech = false
            Remainder = []
        }
        if InSpeech && SpeechSamples >= Self.MinSpeechSamples {
            return Current + Remainder
        }
        return nil
    }
}
