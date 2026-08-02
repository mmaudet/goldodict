import Foundation
import Testing
@testable import GoldodictCore

@Suite("Historique des dictées")
struct DictationHistoryTests {

    private let reference = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ text: String, daysAgo: Double = 0, from reference: Date) -> HistoryEntry {
        HistoryEntry(
            text: text,
            date: reference.addingTimeInterval(-daysAgo * 86_400),
            profileName: "Rédaction"
        )
    }

    @Test("La dernière dictée passe en tête")
    func newestComesFirst() {
        var history = DictationHistory()
        history.insert(entry("première", from: reference), limit: 20, retentionDays: nil, now: reference)
        history.insert(entry("seconde", from: reference), limit: 20, retentionDays: nil, now: reference)
        #expect(history.entries.map(\.text) == ["seconde", "première"])
    }

    @Test("La limite écarte les plus anciennes")
    func limitDropsTheOldest() {
        var history = DictationHistory()
        for index in 1...5 {
            history.insert(entry("dictée \(index)", from: reference), limit: 3, retentionDays: nil, now: reference)
        }
        #expect(history.entries.count == 3)
        #expect(history.entries.map(\.text) == ["dictée 5", "dictée 4", "dictée 3"])
    }

    @Test("La rétention écarte ce qui a passé l'âge")
    func retentionDropsWhatIsTooOld() {
        var history = DictationHistory(entries: [
            entry("hier", daysAgo: 1, from: reference),
            entry("le mois dernier", daysAgo: 31, from: reference),
        ])
        history.prune(limit: 20, retentionDays: 30, now: reference)
        #expect(history.entries.map(\.text) == ["hier"])
    }

    @Test("Une rétention absente ne purge rien par l'âge")
    func nilRetentionKeepsEverything() {
        var history = DictationHistory(entries: [
            entry("il y a dix ans", daysAgo: 3650, from: reference)
        ])
        history.prune(limit: 20, retentionDays: nil, now: reference)
        #expect(history.entries.count == 1)
    }

    @Test("La borne d'âge est franche, pas approximative")
    func retentionBoundaryIsExact() {
        var history = DictationHistory(entries: [
            entry("juste dedans", daysAgo: 29.9, from: reference),
            entry("juste dehors", daysAgo: 30.1, from: reference),
        ])
        history.prune(limit: 20, retentionDays: 30, now: reference)
        #expect(history.entries.map(\.text) == ["juste dedans"])
    }

    @Test("La recherche ignore la casse et les accents")
    func searchFoldsCaseAndDiacritics() {
        let history = DictationHistory(entries: [
            entry("La cour d'appel a statué", from: reference),
            entry("Le délai était expiré", from: reference),
        ])
        #expect(history.matching("STATUE").map(\.text) == ["La cour d'appel a statué"])
        #expect(history.matching("delai").map(\.text) == ["Le délai était expiré"])
    }

    @Test("Une recherche vide rend tout l'historique")
    func emptyQueryReturnsEverything() {
        let history = DictationHistory(entries: [
            entry("une", from: reference),
            entry("deux", from: reference),
        ])
        #expect(history.matching("   ").count == 2)
    }

    @Test("Une recherche sans résultat ne rend rien")
    func unmatchedQueryReturnsNothing() {
        let history = DictationHistory(entries: [entry("une dictée", from: reference)])
        #expect(history.matching("cassation").isEmpty)
    }

    @Test("Une dictée se retire sans emporter les autres")
    func removingOneLeavesTheRest() {
        let keep = entry("à garder", from: reference)
        let drop = entry("à retirer", from: reference)
        var history = DictationHistory(entries: [keep, drop])

        history.remove(id: drop.id)
        #expect(history.entries.map(\.text) == ["à garder"])

        history.remove(id: drop.id)
        #expect(history.entries.count == 1)
    }

    @Test("Vider laisse un registre vide")
    func clearingEmptiesTheRegister() {
        var history = DictationHistory(entries: [entry("une", from: reference)])
        history.removeAll()
        #expect(history.entries.isEmpty)
    }

    @Test("L'étiquette ne porte la date que si la dictée n'est pas du jour")
    func labelCarriesTheDayOnlyWhenNeeded() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt

        let today = entry("aujourd'hui", from: reference)
        let older = entry("avant-hier", daysAgo: 2, from: reference)

        #expect(today.label(relativeTo: reference, calendar: calendar).count == 5)
        #expect(older.label(relativeTo: reference, calendar: calendar).count == 11)
    }

    @Test("Le registre survit à un aller-retour disque")
    func registerSurvivesARoundTrip() throws {
        let history = DictationHistory(entries: [
            entry("la première", from: reference),
            entry("la seconde", daysAgo: 2, from: reference),
        ])

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("historique-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        try history.save(to: url)
        let reloaded = try DictationHistory.load(from: url)
        #expect(reloaded == history)
    }
}
