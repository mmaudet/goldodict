import Foundation
import GoldodictCore
import Observation

/// Historique des dictées, en mémoire par défaut, sur disque à la demande.
///
/// L'application promet que rien ne touche le disque. Ce magasin est la seule voie
/// par laquelle du texte dicté peut y arriver, et elle reste fermée tant que
/// l'utilisateur ne l'ouvre pas : `historyPersisted` est faux au premier lancement
/// et une mise à jour ne le retourne pas.
///
/// Ce qui est écrit ne contient jamais d'audio, ni l'application visée, ni le
/// dossier imputé. Le fichier est un JSON lisible, effaçable à la main.
@Observable
@MainActor
final class HistoryStore {

    /// `~/Library/Application Support/Goldodict/historique.json`
    static var fileURL: URL { SupportDirectory.url(for: "historique.json") }

    private(set) var history = DictationHistory()

    @ObservationIgnored
    private let preferences: Preferences

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    var entries: [HistoryEntry] { history.entries }

    /// Relit le fichier au lancement, si la persistance est active.
    ///
    /// L'élagage se fait à la lecture et pas seulement à l'écriture : la rétention
    /// a pu être raccourcie entre deux lancements, et ce qui a expiré pendant que
    /// l'application était fermée doit disparaître avant d'être affiché.
    func load() {
        guard preferences.historyEnabled, preferences.historyPersisted else { return }

        let url = Self.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            var loaded = try DictationHistory.load(from: url)
            loaded.prune(limit: limit, retentionDays: retentionDays, now: Date())
            history = loaded
            Log.lifecycle.notice("historique chargé : \(self.history.entries.count) dictées")
            save()
        } catch {
            Log.lifecycle.error("historique illisible : \(error.localizedDescription, privacy: .public)")
            history = DictationHistory()
        }
    }

    func record(text: String, profileName: String) {
        guard preferences.historyEnabled else { return }
        history.insert(
            HistoryEntry(text: text, date: Date(), profileName: profileName),
            limit: limit,
            retentionDays: retentionDays,
            now: Date()
        )
        save()
    }

    func matching(_ query: String) -> [HistoryEntry] {
        history.matching(query)
    }

    /// Vide l'historique et le fichier du même geste. Effacer à l'écran sans
    /// effacer sur disque serait le pire des deux mondes.
    func clear() {
        history.removeAll()
        forgetFile()
    }

    /// Retire une dictée. Le fichier suit aussitôt, et disparaît s'il ne reste
    /// rien : un fichier vide sur disque contredirait le geste qu'on vient de faire.
    func remove(_ id: UUID) {
        history.remove(id: id)
        if history.entries.isEmpty {
            forgetFile()
        } else {
            save()
        }
    }

    /// À l'extinction de la persistance : ce qui a été écrit ne doit pas survivre au
    /// retrait du consentement. L'historique de la session en cours, lui, reste.
    func stopPersisting() {
        forgetFile()
    }

    // MARK: - Disque

    private var limit: Int {
        max(1, preferences.historyLimit)
    }

    private var retentionDays: Int? {
        guard preferences.historyPersisted else { return nil }
        let days = preferences.historyRetentionDays
        return days > 0 ? days : nil
    }

    private func save() {
        guard preferences.historyPersisted else { return }
        do {
            let url = Self.fileURL
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try history.save(to: url)
        } catch {
            Log.lifecycle.error("historique non enregistré : \(error.localizedDescription, privacy: .public)")
        }
    }

    private func forgetFile() {
        let url = Self.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
            Log.lifecycle.notice("fichier d'historique effacé")
        } catch {
            Log.lifecycle.error("historique non effacé : \(error.localizedDescription, privacy: .public)")
        }
    }
}
