import Foundation

/// Une dictée retenue dans l'historique.
///
/// Le texte, sa date et le profil qui l'a traitée. Jamais l'audio, jamais
/// l'application visée : ce qui est écrit ici doit pouvoir être lu par-dessus
/// l'épaule sans rien apprendre de plus que le texte lui-même.
public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {

    public let id: UUID
    public let text: String
    public let date: Date
    public let profileName: String

    public init(id: UUID = UUID(), text: String, date: Date, profileName: String) {
        self.id = id
        self.text = text
        self.date = date
        self.profileName = profileName
    }
}

extension HistoryEntry {

    /// « 14:32 » le jour même, « 31/07 14:32 » au-delà.
    ///
    /// L'heure seule suffisait tant que l'historique mourait avec la session. Rendu
    /// persistant, il couvre plusieurs jours, et « 14:32 » ne dit plus lequel.
    public func label(relativeTo now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "dd/MM HH:mm"
        return formatter.string(from: date)
    }
}

/// Registre des dictées, borné en nombre et en âge.
///
/// La structure est pure et ne connaît ni les préférences ni le disque : les deux
/// bornes lui sont passées à chaque opération. Elle sert aussi bien à l'historique
/// de session, qui n'est jamais enregistré, qu'à l'historique persistant, qui l'est
/// sur demande expresse de l'utilisateur.
public struct DictationHistory: Codable, Equatable, Sendable {

    /// Nombre de dictées retenues par défaut, celui de l'historique de session
    /// d'avant la persistance.
    public static let defaultLimit = 20

    /// Un mois. Assez pour retrouver ce qui a été dicté la semaine dernière, assez
    /// peu pour qu'un historique laissé actif ne devienne pas une archive.
    public static let defaultRetentionDays = 30

    public private(set) var entries: [HistoryEntry] = []

    public init(entries: [HistoryEntry] = []) {
        self.entries = entries
    }

    /// Ajoute une dictée en tête, puis élague.
    public mutating func insert(
        _ entry: HistoryEntry,
        limit: Int,
        retentionDays: Int?,
        now: Date
    ) {
        entries.insert(entry, at: 0)
        prune(limit: limit, retentionDays: retentionDays, now: now)
    }

    /// Élague sur les deux bornes : le nombre d'abord, l'âge ensuite.
    ///
    /// `retentionDays` à `nil` désactive la purge par l'âge. Le nombre, lui, borne
    /// toujours : sans lui, un historique de session finirait par tenir la mémoire
    /// d'une journée entière de dictée.
    public mutating func prune(limit: Int, retentionDays: Int?, now: Date) {
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
        guard let retentionDays, retentionDays > 0 else { return }
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86_400)
        entries.removeAll { $0.date < cutoff }
    }

    public mutating func removeAll() {
        entries.removeAll()
    }

    /// Retire une dictée et une seule.
    ///
    /// Tout effacer est un geste de ménage ; retirer une ligne en est un autre, celui
    /// de la phrase qu'on ne veut pas voir rester. Sans lui, se débarrasser d'une
    /// dictée sensible coûtait tout le reste.
    public mutating func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    /// Recherche insensible à la casse et aux accents, comme le lexique.
    ///
    /// Une requête vide rend tout : le champ de recherche ne doit pas vider la liste
    /// tant qu'on n'a rien tapé.
    public func matching(_ query: String) -> [HistoryEntry] {
        let needle = Self.fold(query)
        guard !needle.isEmpty else { return entries }
        return entries.filter { Self.fold($0.text).contains(needle) }
    }

    private static func fold(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Disque

    public static func load(from url: URL) throws -> DictationHistory {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DictationHistory.self, from: data)
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
