import AVFoundation
import Foundation

/// Moteur Parakeet de NVIDIA, accéléré par MLX sur puce Apple.
///
/// Même architecture que `WhisperMLXEngine` : un démon Python maintenu en vie, un
/// dialogue JSON ligne par ligne, l'audio transmis en PCM brut par fichier
/// temporaire. Charger le modèle à chaque dictée coûterait plusieurs secondes.
///
/// **Le modèle doit être une v3.** Les `parakeet-tdt-0.6b` antérieurs sont anglais
/// uniquement ; seule la v3 couvre les vingt-cinq langues européennes, dont le
/// français. Choisir une v2 par mégarde donnerait de l'anglais phonétique.
///
/// Deux différences de nature avec Whisper méritent d'être connues avant de le
/// choisir. Parakeet **détecte la langue seul** et n'accepte pas qu'on la lui
/// impose. Et il n'a **pas d'équivalent de `initial_prompt`** : le drapeau
/// `biaiser` du lexique, qui oriente la reconnaissance en amont chez Apple et chez
/// Whisper, reste sans effet ici. Le lexique continue de corriger après coup, ce
/// qui reste le gros de son travail, mais le biais amont est perdu.
final class ParakeetMLXEngine: TranscriptionEngine {

    let identifier = "parakeet-mlx"
    var displayName: String { "Parakeet (\(Self.shortName(of: model)))" }

    let model: String

    private let session: Session

    init(model: String = ParakeetMLXEngine.defaultModel) {
        self.model = model
        self.session = Session(model: model)
    }

    static let defaultModel = "mlx-community/parakeet-tdt-0.6b-v3"

    static func shortName(of repository: String) -> String {
        repository.split(separator: "/").last.map(String.init)?
            .replacingOccurrences(of: "parakeet-", with: "") ?? repository
    }

    /// Le préprocesseur de Parakeet attend du 16 kHz mono en virgule flottante,
    /// comme Whisper. Le sidecar le vérifie auprès du modèle plutôt que de s'y fier.
    func preferredAudioFormat() async -> AVAudioFormat {
        AudioCapture.whisperFormat
    }

    /// Parakeet transcrit par lots : rien à émettre pendant que l'on parle.
    /// `contextualStrings` est ignoré, faute d'un biais amont dans ce moteur.
    func start(
        locale: Locale,
        contextualStrings: [String],
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws {
        await session.begin(model: model)
    }

    func feed(_ buffer: AVAudioPCMBuffer) async {
        await session.accumulate(buffer)
    }

    func finish() async throws -> String {
        try await session.transcribe()
    }

    func cancel() async {
        await session.reset()
    }

    func shutdown() async {
        await session.shutdown()
    }

    /// Le paquet `parakeet-mlx` est-il installé ?
    static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: ParakeetDaemon.interpreter)
    }

    static var unavailabilityReason: String? {
        isAvailable ? nil : "parakeet-mlx n'est pas installé — pipx install parakeet-mlx"
    }
}

// MARK: - Session

private actor Session {

    /// Même seuil que Whisper, et pour la même raison : un modèle de transcription
    /// à qui l'on donne du silence invente du texte.
    private static let silenceThreshold: Float = 0.01

    private var samples: [Float] = []
    private var model: String
    private var daemon: ParakeetDaemon?

    init(model: String) {
        self.model = model
    }

    func begin(model: String) {
        samples.removeAll(keepingCapacity: true)
        self.model = model
    }

    func accumulate(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    func transcribe() async throws -> String {
        defer { samples.removeAll(keepingCapacity: true) }

        guard !samples.isEmpty else { return "" }

        let peak = samples.reduce(Float(0)) { Swift.max($0, abs($1)) }
        guard peak >= Self.silenceThreshold else {
            Log.engine.notice("dictée écartée : crête \(peak) sous le seuil de silence")
            return ""
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("goldodict-\(UUID().uuidString).f32")
        defer { try? FileManager.default.removeItem(at: url) }

        try samples.withUnsafeBufferPointer { pointer in
            let data = Data(buffer: pointer)
            try data.write(to: url, options: .atomic)
        }

        let response = try await daemonInstance().send([
            "cmd": "transcribe",
            "path": url.path,
            "model": model,
        ])
        guard response["ok"] as? Bool == true else {
            throw TranscriptionEngineError.failed(
                response["error"] as? String ?? "échec de la transcription Parakeet"
            )
        }
        return (response["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    func shutdown() {
        daemon?.terminate()
        daemon = nil
    }

    private func daemonInstance() throws -> ParakeetDaemon {
        if let daemon, daemon.isRunning { return daemon }
        let daemon = try ParakeetDaemon()
        self.daemon = daemon
        return daemon
    }
}

// MARK: - Démon Python

/// Jumeau du démon Whisper, à l'interpréteur et au script près.
///
/// La duplication est assumée pour l'instant : les deux démons ne partagent que
/// leur forme, et factoriser demanderait de toucher au moteur Whisper, qui marche.
/// À reprendre le jour où un troisième sidecar apparaîtrait.
private final class ParakeetDaemon {

    static let interpreter = NSHomeDirectory() + "/.local/pipx/venvs/parakeet-mlx/bin/python"

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private var buffer = Data()

    var isRunning: Bool { process.isRunning }

    init() throws {
        guard let script = Bundle.main.resourceURL?
            .appendingPathComponent("sidecar/goldodict_parakeet.py"),
              FileManager.default.fileExists(atPath: script.path) else {
            throw TranscriptionEngineError.unavailable("Parakeet (script absent du bundle)")
        }
        guard FileManager.default.isExecutableFile(atPath: Self.interpreter) else {
            throw TranscriptionEngineError.unavailable("Parakeet (interpréteur Python introuvable)")
        }

        process.executableURL = URL(fileURLWithPath: Self.interpreter)
        process.arguments = [script.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Log.engine.debug("parakeet stderr : \(text, privacy: .public)")
        }

        try process.run()
        Log.engine.notice("démon Parakeet démarré")
    }

    func send(_ request: [String: Any]) async throws -> [String: Any] {
        let payload = try JSONSerialization.data(withJSONObject: request)
        input.fileHandleForWriting.write(payload)
        input.fileHandleForWriting.write(Data("\n".utf8))
        return try readLine()
    }

    private func readLine() throws -> [String: Any] {
        while true {
            if let index = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<index]
                buffer.removeSubrange(buffer.startIndex...index)
                guard !line.isEmpty else { continue }
                guard let object = try JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    throw TranscriptionEngineError.failed("réponse Parakeet illisible")
                }
                return object
            }

            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else {
                throw TranscriptionEngineError.failed("démon Parakeet interrompu")
            }
            buffer.append(chunk)
        }
    }

    func terminate() {
        errors.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }

    deinit {
        terminate()
    }
}
