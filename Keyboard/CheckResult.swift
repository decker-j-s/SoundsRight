import Foundation

// Who you're writing to. Shared by the iPhone and Mac switch.
// `String` raw values ("casual"…) are what gets saved and sent to the model.
enum Tone: String, CaseIterable, Identifiable {
    case casual, polite, formal
    var id: String { rawValue }
    var label: String { rawValue.capitalized }   // "Casual", "Polite", "Formal"
}

// The JSON the model sends back. Same shape as check.py:
// { verdict, corrected, changes: [{from, to, reason}], native_version }
//
// `Codable` lets Swift turn JSON into this struct automatically.
// `CodingKeys` maps the snake_case JSON name to a Swift-style name.
struct CheckResult: Codable, Equatable {
    let verdict: String          // "natural", "not_natural", "error" or "unclear"
    let corrected: String
    let changes: [Change]
    let nativeVersion: String

    struct Change: Codable, Hashable {
        let from: String
        let to: String
        let reason: String

        // How much room this change needs on screen. Shared so the iPhone
        // and Mac lay out change cards the same way.
        //   tiny:   不 → 没                 (reason beside it)
        //   medium: 去中国在明年 → 明年去中国  (side by side, reason below)
        //   long:   "sign up for the class…" → 报名…  (stacked, text wraps)
        enum Size { case tiny, medium, long }

        var size: Size {
            if from.count + to.count <= 6 { return .tiny }
            if from.count <= 8 && to.count <= 8 { return .medium }
            return .long
        }
    }

    enum CodingKeys: String, CodingKey {
        case verdict, corrected, changes
        case nativeVersion = "native_version"
    }

    // The guardrail from check.py: if the model says "natural", or its
    // corrected text is identical to what the user wrote, we show ✓ and
    // no changes, whatever else it returned.
    //
    // "unclear" (the model couldn't tell what the message means) is checked
    // first: its corrected text is the original too, and without this it
    // would wrongly show as ✓ natural.
    var isUnclear: Bool { verdict == "unclear" }

    func isNatural(original: String) -> Bool {
        !isUnclear && (verdict == "natural" || corrected == original)
    }

    // The changes to show on screen, cleaned up in case the model slips:
    // skips empty entries, and fills in a blank reason so the card never
    // has a mysterious gap. (The red/green line comes from the diff, so
    // it's always complete even if this list isn't.)
    var displayChanges: [Change] {
        changes
            .filter { !($0.from.isEmpty && $0.to.isEmpty) }
            .map { change in
                let reason = change.reason.trimmingCharacters(in: .whitespacesAndNewlines)
                return reason.isEmpty
                    ? Change(from: change.from, to: change.to, reason: "No explanation given for this change.")
                    : change
            }
    }
}

// The fixed tag lists for the mistake journal. Shared by the iPhone and Mac,
// and sent to the model as the allowed values (see ClaudeClient.schema).
// check.py has the same lists; keep them in sync.
enum Tags {
    static let topics = [
        "making plans", "food & restaurants", "booking & reservations", "school & classes",
        "work", "shopping", "travel & directions", "feelings & relationships", "health",
        "small talk", "other",
    ]
    static let mistakeTypes = [
        "grammar", "word choice", "word order", "measure word", "particle",
        "missing word", "tone", "english gap", "other",
    ]
}

/// The grader's answer for one Practice › Redo attempt.
struct GradeResult: Codable, Equatable {
    let verdict: String      // "correct" | "not_natural" | "error" | "different" | "unclear"
    let reason: String       // about what the learner typed, in English
    let corrected: String    // their answer with the fewest edits to make it right
    // Drills only (Redo leaves these out): on a correct answer, how a native
    // would usually text it, plus why. Empty when the answer already sounds native.
    var native: String? = nil
    var tip: String? = nil
}

// MARK: - Practice › Say it naturally

/// One drill: an English situation to text in Chinese, the weak point it
/// practices, and one natural answer (shown as "Another way to say it").
struct Drill: Codable, Equatable {
    let point: String
    let situation: String
    let example: String
}

struct DrillSet: Codable {
    let drills: [Drill]
}
