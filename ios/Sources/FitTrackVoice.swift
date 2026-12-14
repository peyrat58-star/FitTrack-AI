import SwiftUI
import Speech
import AVFoundation

@main struct FitTrackVoiceApp: App {
    var body: some Scene { WindowGroup { VoiceView() } }
}

@MainActor final class VoiceCoach: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var status = "Prêt"
    @Published var transcript = ""
    @Published var answer = ""
    @Published var listening = false
    @Published var speaking = false
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
    private let synth = AVSpeechSynthesizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tap = false
    @AppStorage("voiceSeries") var series = 0
    @AppStorage("voiceCharge") var charge = 0.0
    @Published var restUntil: Date?
    override init() { super.init(); synth.delegate = self }
    func start() async {
        guard !listening, !speaking else { return }
        let speech = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        guard speech == .authorized, mic else { status = "Autorise le micro et la reconnaissance dans Réglages."; return }
        guard let recognizer, recognizer.isAvailable else { status = "Reconnaissance indisponible"; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            request = req
            transcript = ""
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { status = "Micro indisponible"; return }
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
            tap = true
            engine.prepare()
            try engine.start()
            listening = true
            status = "Je t’écoute…"
            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.listening else { return }
                    if let result { self.transcript = result.bestTranscription.formattedString }
                    if result?.isFinal == true { self.finish() }
                    else if error != nil { self.stop(); self.status = "Écoute interrompue. Réessaie." }
                }
            }
        } catch { stop(); status = error.localizedDescription }
    }
    func stop() {
        listening = false
        engine.stop()
        if tap { engine.inputNode.removeTap(onBus: 0); tap = false }
        request?.endAudio()
        task?.cancel()
        task = nil; request = nil
    }
    func finish() {
        stop()
        let q = transcript.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        guard !q.isEmpty else { status = "Aucune commande reconnue"; return }
        if q.contains("bilan") { reply("Tu as enregistré \(series) séries.") }
        else if q.contains("combien") && q.contains("repos") {
            reply("Il reste \(max(0, Int(restUntil?.timeIntervalSinceNow ?? 0))) secondes.")
        } else if q.contains("serie") && (q.contains("termine") || q.contains("fini")) {
            series += 1; restUntil = Date().addingTimeInterval(90)
            reply("Série enregistrée. Repos de 90 secondes.")
        } else if q.contains("repos") {
            restUntil = Date().addingTimeInterval(90); reply("Repos de 90 secondes lancé.")
        } else { reply("Essaie : bilan, série terminée ou lance le repos.") }
    }
    func reply(_ text: String) {
        answer = text
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { status = "Audio indisponible"; return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        speaking = true; status = "Je te réponds…"; synth.speak(utterance)
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = false; self.status = "Prêt" }
    }
}
struct VoiceView: View {
    @StateObject private var coach = VoiceCoach()
    var body: some View {
        VStack(spacing: 24) {
            Text("FitTrack AI Voice").font(.title.bold())
            Text("Ton coach sportif vocal").foregroundStyle(.secondary)
            Spacer()
            ZStack {
                Circle().fill(RadialGradient(colors: [.white, .purple, Color(red: 0.345, green: 0.024, blue: 0.533), .black], center: .center, startRadius: 0, endRadius: 130))
                Image(systemName: "waveform").font(.system(size: 65, weight: .light))
            }.frame(width: 230, height: 230)
            .scaleEffect(coach.listening || coach.speaking ? 1.08 : 1)
            .animation(.easeInOut(duration: 0.4), value: coach.listening || coach.speaking)
            Text(coach.status).font(.headline)
            Text(coach.transcript).foregroundStyle(.secondary)
            Text(coach.answer).multilineTextAlignment(.center)
            Spacer()
            Button {
                if coach.listening { coach.finish() } else { Task { await coach.start() } }
            } label: {
                Label(coach.listening ? "Terminer" : "Parler", systemImage: coach.listening ? "stop.fill" : "mic.fill")
                    .padding().frame(maxWidth: .infinity).background(Color(red: 0.345, green: 0.024, blue: 0.533)).clipShape(Capsule())
            }.disabled(coach.speaking)
            Button("Tester la voix") { coach.reply("Bonjour, je suis ton coach FitTrack.") }.disabled(coach.listening || coach.speaking)
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).foregroundStyle(.white).preferredColorScheme(.dark)
    }
}
