import Foundation
import Combine

// Loads the mistake journal (saved by the keyboard into the shared App Group
// folder) and works out the patterns the Journal tab shows.
final class JournalStore: ObservableObject {
    @Published private(set) var entries: [JournalEntry] = []

    // Load right away, so the very first screen already has your mistakes
    // (otherwise the Journal flashes its empty screen for a split second).
    init() { reload() }

    /// Re-read the file. Called whenever the app comes to the front, because
    /// the keyboard keeps saving new corrections while the app is closed.
    func reload() {
        entries = Journal.load().sorted { $0.date > $1.date }   // newest first
    }

    func delete(_ entry: JournalEntry) {
        Journal.delete(id: entry.id)
        reload()
    }

    // MARK: - Patterns

    /// One language point you've made a mistake on, e.g. "time words go before the verb".
    struct Pattern: Identifiable {
        let point: String
        let examples: [JournalEntry]     // the corrections that contain this point
        var id: String { point }
        var count: Int { examples.count }

        /// "making plans" if most examples were about that (only when there's a clear winner).
        var mainTopic: String? {
            let topics = examples.compactMap(\.topic).filter { $0 != "other" }
            guard topics.count >= 2 else { return nil }
            let counts = Dictionary(grouping: topics, by: { $0 }).mapValues(\.count)
            guard let best = counts.max(by: { $0.value < $1.value }), best.value * 2 > topics.count else { return nil }
            return best.key
        }
    }

    /// Corrections from the last 30 days.
    private var recent30Days: [JournalEntry] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        return entries.filter { $0.date >= cutoff }
    }

    /// Grammar, word choice, tone, etc., most common first (English gaps are listed separately).
    var patterns: [Pattern] {
        group(recent30Days, where: { $0.type != "english gap" })
    }

    /// English words you had to fill in, like "订 = book / reserve".
    var wordsLookedUp: [Pattern] {
        group(recent30Days, where: { $0.type == "english gap" })
    }

    /// Every correction that contains `point` (all time, newest first).
    func examples(of point: String) -> [JournalEntry] {
        entries.filter { $0.items.contains { $0.point == point } }
    }

    // MARK: - Practice

    /// Weak points for "Say it naturally": your most common grammar and word
    /// points (all time), each with its newest real mistake for the drill writer.
    func drillPoints(limit: Int = 5) -> [(point: String, original: String, corrected: String)] {
        group(entries, where: { $0.point != nil })
            .prefix(limit)
            .compactMap { p in
                guard let newest = p.examples.max(by: { $0.date < $1.date }) else { return nil }
                return (p.point, newest.original, newest.corrected)
            }
    }

    /// Past mistakes to redo: the ones whose language points come up most
    /// often in your journal, then the most recent. One per message.
    func redoSet(limit: Int = 5) -> [JournalEntry] {
        // How often each point appears across the whole journal.
        var pointCounts: [String: Int] = [:]
        for entry in entries {
            for point in Set(entry.items.compactMap(\.point)) { pointCounts[point, default: 0] += 1 }
        }
        func score(_ e: JournalEntry) -> Int {
            Set(e.items.compactMap(\.point)).map { pointCounts[$0] ?? 0 }.max() ?? 0
        }
        var seen = Set<String>()
        return entries
            .filter { seen.insert($0.original).inserted }          // skip repeats of the same message
            .sorted { score($0) != score($1) ? score($0) > score($1) : $0.date > $1.date }
            .prefix(limit)
            .map { $0 }
    }

    private func group(_ list: [JournalEntry], where include: (JournalEntry.Item) -> Bool) -> [Pattern] {
        var byPoint: [String: [JournalEntry]] = [:]
        for entry in list {
            // Count each point once per correction, even if it appears twice in it.
            let points = Set(entry.items.filter(include).compactMap(\.point))
            for point in points { byPoint[point, default: []].append(entry) }
        }
        return byPoint
            .map { Pattern(point: $0.key, examples: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.point < $1.point }
    }
}
