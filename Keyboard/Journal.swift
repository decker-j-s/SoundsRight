import Foundation

// The mistake journal: every correction, saved on this device with its tags,
// so it can be reviewed and practiced later. Nothing here is uploaded.
//
// Shared by the iPhone keyboard and the Mac app (the Mac links to this file).
// For now each device keeps its own file. Once the paid Apple account is
// active, the iPhone version moves to a shared "App Group" folder so the
// iPhone app can read what the keyboard saved.

/// What tag-prompt.md returns for one correction.
struct TagResult: Codable {
    let topic: String
    let labels: [Label]

    struct Label: Codable {
        let type: String     // e.g. "grammar", "english gap" (see Tags.mistakeTypes)
        let point: String    // e.g. "不 vs 没 for past actions"
    }
}

/// One saved correction.
struct JournalEntry: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let tone: String         // "casual", "polite", "formal"
    let verdict: String      // "not_natural" or "error"
    let original: String
    let corrected: String
    var topic: String?       // nil if tagging failed (the mistake is still saved)
    var items: [Item]

    struct Item: Codable {
        let from: String
        let to: String
        let reason: String
        var type: String?
        var point: String?
    }
}

enum Journal {
    /// The shared folder that both the keyboard and the iPhone app can read
    /// (set up as an "App Group" in both targets' .entitlements files).
    static let appGroup = "group.com.jacobdecker.AccuracyKeyboard"

    /// Where journal.json lives on this device.
    ///  - iPhone: the shared App Group folder, so the app can show what the keyboard saved
    ///  - Mac:    …/Application Support/AccuracyKeyboard/
    static var fileURL: URL {
        let fm = FileManager.default
        // This device's own private folder (where the journal lived before App Groups).
        let privateFolder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AccuracyKeyboard", isDirectory: true)

        #if os(iOS)
        if let shared = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            let file = shared.appendingPathComponent("journal.json")
            // One-time move: bring over anything the keyboard saved before.
            let oldFile = privateFolder.appendingPathComponent("journal.json")
            if !fm.fileExists(atPath: file.path), fm.fileExists(atPath: oldFile.path) {
                try? fm.moveItem(at: oldFile, to: file)
            }
            return file
        }
        #endif

        try? fm.createDirectory(at: privateFolder, withIntermediateDirectories: true)
        return privateFolder.appendingPathComponent("journal.json")
    }

    static func load() -> [JournalEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([JournalEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [JournalEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    static func delete(id: UUID) {
        save(load().filter { $0.id != id })
    }

    static func add(_ entry: JournalEntry) {
        var entries = load()
        entries.append(entry)
        save(Array(entries.suffix(2000)))   // keep the most recent 2,000
    }

    /// Point names already in the journal (most recent first), so the
    /// tagger reuses them and the same mistake keeps the same name.
    static func existingPoints(limit: Int = 60) -> [String] {
        var seen = Set<String>()
        var points: [String] = []
        for entry in load().reversed() {
            for point in entry.items.compactMap(\.point) where !seen.contains(point) {
                seen.insert(point)
                points.append(point)
                if points.count == limit { return points }
            }
        }
        return points
    }

    /// Saves a correction to the journal right away, then labels it.
    /// Saving first matters: iOS can pause the keyboard as soon as you switch
    /// away, and the labeling request takes a few seconds. If labeling gets
    /// cut off or fails, the correction is still saved, just without labels.
    static func record(original: String, result: CheckResult, tone: Tone) async {
        let changes = result.displayChanges
        guard !changes.isEmpty else { return }   // only corrections go in the journal

        // 1. Save now, without labels.
        var entry = JournalEntry(date: Date(), tone: tone.rawValue, verdict: result.verdict,
                                 original: original, corrected: result.corrected, topic: nil,
                                 items: changes.map { JournalEntry.Item(from: $0.from, to: $0.to, reason: $0.reason) })
        add(entry)

        // 2. Label it, then update the saved entry.
        guard let tags = try? await ClaudeClient.tag(original: original, result: result, tone: tone,
                                                     existingPoints: existingPoints()) else { return }
        entry.topic = tags.topic
        // Line labels up with changes; extra labels are ignored, missing ones stay empty.
        for i in entry.items.indices where i < tags.labels.count {
            entry.items[i].type = tags.labels[i].type
            entry.items[i].point = tags.labels[i].point
        }
        update(entry)
    }

    /// Replaces a saved entry (matched by id) with a newer version of it.
    static func update(_ entry: JournalEntry) {
        var entries = load()
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index] = entry
        save(entries)
    }
}

/// What word-prompt.md returns for one word (see ClaudeClient.explainWord).
struct WordExplanation: Codable {
    let meaning: String
    let howToUse: String
    let pairings: [String]
    let examples: [Example]
    let watchOut: [WatchOut]   // zero or one

    struct Example: Codable { let chinese: String; let english: String }
    struct WatchOut: Codable { let word: String; let meaning: String; let note: String }

    enum CodingKeys: String, CodingKey {
        case meaning, pairings, examples
        case howToUse = "how_to_use"
        case watchOut = "watch_out"
    }
}

/// Saved word explanations (words.json, next to journal.json), so each word
/// is only explained once.
enum WordNotes {
    static var fileURL: URL {
        Journal.fileURL.deletingLastPathComponent().appendingPathComponent("words.json")
    }

    static func load() -> [String: WordExplanation] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: WordExplanation].self, from: data)) ?? [:]
    }

    static func saved(for point: String) -> WordExplanation? { load()[point] }

    static func save(_ explanation: WordExplanation, for point: String) {
        var all = load()
        all[point] = explanation
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let data = try? encoder.encode(all) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// Saved explanation if there is one, otherwise ask Claude and save it.
    static func explanation(for point: String) async throws -> WordExplanation {
        if let saved = saved(for: point) { return saved }
        let fresh = try await ClaudeClient.explainWord(point)
        save(fresh, for: point)
        return fresh
    }
}
