import Foundation

// Sends one message to the Claude API and decodes the CheckResult.
// Plain URLSession (Apple's built-in networking), no extra libraries,
// which keeps the keyboard extension small.
enum ClaudeClient {
    // The default for small jobs (journal labels): fast and very cheap.
    static let model = "claude-haiku-5-5"

    // The check itself (keyboard + Mac). Sonnet at low effort, chosen
    // 2026-12-06: on 70 real mistakes + 84 natural/test messages it caught
    // every mistake and changed no correct message, at ~1.7 s, where Haiku
    // (medium) missed 10 of 70 at ~2.1 s. Costs more per check, so the
    // prompt is cached (see `send`).
    static let checkModel = "claude-sonnet-5-5"

    // Settings shared by the keyboard and the iPhone app (the App Group), so
    // one phone has one ID. On the Mac it's just the Mac's own settings file.
    private static let settings = UserDefaults(suiteName: "group.com.jacobdecker.AccuracyKeyboard") ?? .standard

    /// An anonymous ID for this phone or Mac: a random UUID made once, then
    /// kept. The server uses it for the daily limits (and, if sharing is on,
    /// to group checks). It isn't tied to a name, number or Apple ID.
    static var deviceID: String {
        if let id = settings.string(forKey: "deviceID") { return id }
        let id = UUID().uuidString
        settings.set(id, forKey: "deviceID")
        return id
    }

    /// Whether checks are saved on the server to improve the keyboard.
    /// The onboarding switch will set "shareChecks". Until it exists: on for
    /// builds from Xcode (Debug, i.e. Jacob's own phone), off for TestFlight
    /// and App Store builds (Release), so testers are never saved without
    /// saying yes. The Mac app (a Release build) is turned on by hand with
    /// `defaults write group.com.jacobdecker.AccuracyKeyboard shareChecks -bool true`.
    static var shareChecks: Bool {
        if settings.object(forKey: "shareChecks") != nil { return settings.bool(forKey: "shareChecks") }
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// The server's ID for the last saved check (only when sharing is on),
    /// so Replace / Undo / Use native and 👎 can be recorded for it.
    static var lastCheckID: String?

    /// "Delete my data": the server deletes every check this device shared.
    /// Then the device gets a new anonymous ID, so anything shared later
    /// isn't linked to the old data.
    static func deleteSharedData() async throws {
        var request = URLRequest(url: URL(string: Secrets.serverURL + "/delete")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(Secrets.appToken, forHTTPHeaderField: "x-app-token")
        request.setValue(deviceID, forHTTPHeaderField: "x-device-id")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw CheckError.http(status, String(decoding: data, as: UTF8.self)) }
        settings.removeObject(forKey: "deviceID")   // the next request makes a new one
        lastCheckID = nil
    }

    /// Replace and Use native both put text in the message box; this tells
    /// them apart and reports which one it was.
    static func reportReplace(with text: String, result: CheckResult) {
        let usedNative = text == result.nativeVersion && text != result.corrected
        reportAction(usedNative ? "native" : "replace")
    }

    /// Tell the server what the user did with the last check: "replace",
    /// "undo" or "native". Runs in the background; if it fails, nothing
    /// changes for the user.
    static func reportAction(_ action: String) {
        guard let id = lastCheckID else { return }
        report(to: "/action", ["checkId": id, "action": action])
    }

    /// Tell the server the user tapped 👎 on the last check (or picked a
    /// reason, or took it back: nil). The values are in Feedback.swift.
    static func reportFeedback(_ feedback: String?) {
        guard let id = lastCheckID else { return }
        // NSNull is how JSONSerialization writes `null`.
        report(to: "/feedback", ["checkId": id, "feedback": feedback ?? NSNull()])
    }

    private static var lastReport: Task<Void, Never>?

    /// Sends one small report. Each waits for the one before it, so quick taps
    /// (👎, then a reason) reach the server in the order they were made.
    private static func report(to path: String, _ body: [String: Any]) {
        var request = URLRequest(url: URL(string: Secrets.serverURL + path)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue(Secrets.appToken, forHTTPHeaderField: "x-app-token")
        request.setValue(deviceID, forHTTPHeaderField: "x-device-id")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let ready = request, previous = lastReport
        lastReport = Task {
            await previous?.value
            _ = try? await URLSession.shared.data(for: ready)
        }
    }

    enum CheckError: LocalizedError {
        case noFullAccess
        case http(Int, String)
        case unexpected(String)

        var errorDescription: String? {
            switch self {
            case .noFullAccess:
                return "Turn on Allow Full Access: Settings › General › Keyboard › Keyboards › SoundsRight."
            case .http(429, let body) where body.contains("daily_limit"):
            return "That's today's limit of checks. It resets tomorrow."
        case .http(let code, let body):
                return "API error \(code): \(body.prefix(200))"
            case .unexpected(let why):
                return why
            }
        }
    }

    // The prompts (Keyboard/*.md) live on the server now: Server/src/index.ts
    // builds them in when it's deployed, and check.py reads the same files.
    // The JSON schema the answer must follow. "Structured outputs" makes
    // the API guarantee the reply matches it, so decoding can't fail on
    // a stray sentence of chat.
    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "verdict": ["type": "string", "enum": ["natural", "not_natural", "error", "unclear"]],
            "corrected": ["type": "string"],
            "changes": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "from": ["type": "string"],
                        "to": ["type": "string"],
                        "reason": ["type": "string"],
                    ],
                    "required": ["from", "to", "reason"],
                    "additionalProperties": false,
                ],
            ],
            "native_version": ["type": "string"],
        ],
        "required": ["verdict", "corrected", "changes", "native_version"],
        "additionalProperties": false,
    ]

    static func check(_ message: String, tone: Tone = .casual) async throws -> CheckResult {
        // Casual sends just the message (same as before tones existed).
        // Polite/Formal put a tone line first; prompt.md says it's not part
        // of the message.
        let content = tone == .casual ? message : "[tone: \(tone.rawValue)]\n" + message
        // Very rarely the model sends back a broken answer: "not natural" but
        // with an empty fix or no changes listed (the screen then showed the
        // whole message crossed out). If that happens, ask again once,
        // the same way tapping Check a second time fixed it.
        // Also ask again once if the change cards don't match the corrected
        // sentence (a card said 的 was removed, but the sentence kept it).
        // If the second answer doesn't match either, show it anyway.
        var mismatched: CheckResult? = nil
        for _ in 1...2 {
            let json = try await send(task: "check", user: content, schema: schema,
                                      effort: "low", maxTokens: 4000, model: checkModel)
            let decoded = try JSONDecoder().decode(CheckResult.self, from: json)
            let result = chinesePunctuation(decoded, original: message)
            if isBroken(result, original: message) { continue }
            if cardsMatch(result, original: message) { return result }
            mismatched = result
        }
        if let result = mismatched { return result }
        throw CheckError.unexpected("Couldn't get a clear answer. Tap Check to try again.")
    }

    /// The model sometimes writes English punctuation in a Chinese fix
    /// (高,我很满足 instead of 高，我很满足). That shows up as a change the
    /// learner never needed, and makes the cards check fail for no reason.
    /// So an English , ? ! : ; right after a Chinese character becomes the
    /// Chinese one, unless the learner typed that English mark themselves.
    static func chinesePunctuation(_ r: CheckResult, original: String) -> CheckResult {
        let chineseMark: [Character: Character] = [",": "，", "?": "？", "!": "！", ":": "：", ";": "；"]
        func fix(_ text: String) -> String {
            var out = ""
            var previous: Character? = nil
            for ch in text {
                if let wide = chineseMark[ch], !original.contains(ch),
                   let p = previous, isChineseCharacter(p) {
                    out.append(wide)
                } else {
                    out.append(ch)
                }
                previous = ch
            }
            return out
        }
        return CheckResult(verdict: r.verdict,
                           corrected: fix(r.corrected),
                           changes: r.changes.map { .init(from: fix($0.from), to: fix($0.to), reason: $0.reason) },
                           nativeVersion: fix(r.nativeVersion))
    }

    private static func isChineseCharacter(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
    }

    /// True if doing what the change cards say to the original message gives
    /// exactly the corrected sentence. Each card's `from` is swapped for its
    /// `to`, in order. If a card can't be applied (its `from` is empty or not
    /// in the message), we can't tell, so we trust the answer.
    static func cardsMatch(_ r: CheckResult, original: String) -> Bool {
        guard r.verdict == "not_natural" || r.verdict == "error", r.corrected != original else { return true }
        var text = original
        for change in r.changes {
            guard !change.from.isEmpty, let range = text.range(of: change.from) else { return true }
            text.replaceSubrange(range, with: change.to)
        }
        // Spaces and punctuation don't count: "我想 sign up 这个课" → "我想报名这个课"
        // drops the spaces around the English, and a comma the model added
        // without a card still shows in the red/green view.
        return lettersOnly(text) == lettersOnly(r.corrected)
    }

    private static func lettersOnly(_ s: String) -> String {
        s.filter { !$0.isWhitespace && !$0.isPunctuation }
    }

    /// A "fix" that has nothing in it: an empty corrected message, or a
    /// not-natural verdict that lists no changes. (A "fix" that equals the
    /// original is fine: the screen already shows that as ✓ natural.)
    static func isBroken(_ r: CheckResult, original: String) -> Bool {
        guard r.verdict == "not_natural" || r.verdict == "error", r.corrected != original else { return false }
        return r.corrected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || r.changes.isEmpty
    }

    // MARK: - Tagging for the mistake journal

    // A separate, second request (tag-prompt.md) that labels a correction
    // after it's already on screen. Kept apart from the check so labeling
    // can't nudge the check into "fixing" things that were fine.
    static let tagSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "topic": ["type": "string", "enum": Tags.topics],
            "labels": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "type": ["type": "string", "enum": Tags.mistakeTypes],
                        "point": ["type": "string"],
                    ],
                    "required": ["type", "point"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["topic", "labels"],
        "additionalProperties": false,
    ]

    /// Labels a correction: topic + one (type, point) per change.
    /// `existingPoints` are labels already in the journal, so the same
    /// mistake keeps the same name.
    static func tag(original: String, result: CheckResult, tone: Tone,
                    existingPoints: [String]) async throws -> TagResult {
        let changes = result.displayChanges.enumerated().map { i, c in
            "\(i + 1). \(c.from.isEmpty ? "—" : c.from) → \(c.to.isEmpty ? "—" : c.to) (\(c.reason))"
        }.joined(separator: "\n")
        var user = ""
        if !existingPoints.isEmpty {
            user += "Existing point names:\n" + existingPoints.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        user += "Tone: \(tone.rawValue)\nOriginal: \(original)\nCorrected: \(result.corrected)\nChanges:\n\(changes)"
        let json = try await send(task: "tag", user: user, schema: tagSchema,
                                  effort: "low", maxTokens: 2000)
        return try JSONDecoder().decode(TagResult.self, from: json)
    }

    // MARK: - Word explanations (the app's "Words you looked up" screen)

    // Explaining a word is a little lesson the learner will memorize, so it
    // uses the smarter model. Each word is explained once and then saved on
    // the phone (WordNotes), so the higher price is paid only once per word.
    static let wordModel = "claude-sonnet-5-5"

    static let wordSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "meaning": ["type": "string"],
            "how_to_use": ["type": "string"],
            "pairings": ["type": "array", "items": ["type": "string"]],
            "examples": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": ["chinese": ["type": "string"], "english": ["type": "string"]],
                    "required": ["chinese", "english"],
                    "additionalProperties": false,
                ],
            ],
            "watch_out": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "word": ["type": "string"],
                        "meaning": ["type": "string"],
                        "note": ["type": "string"],
                    ],
                    "required": ["word", "meaning", "note"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["meaning", "how_to_use", "pairings", "examples", "watch_out"],
        "additionalProperties": false,
    ]

    /// `point` is the journal label, e.g. "订 = book / reserve".
    static func explainWord(_ point: String) async throws -> WordExplanation {
        let json = try await send(task: "word", user: "Word: \(point)", schema: wordSchema,
                                  effort: "medium", maxTokens: 4000, model: wordModel)
        return try JSONDecoder().decode(WordExplanation.self, from: json)
    }

    // MARK: - Practice › Redo grader

    // Grades a redo answer against the ORIGINAL mistake: same message?
    // mistake fixed? natural? right tone? Sonnet, because in testing it got
    // 108/108 on grade-tests.txt (3 runs) where Haiku missed 1-3 per run,
    // at the same speed (~2 s). See Keyboard/grade-prompt.md.
    static let gradeModel = "claude-sonnet-5-5"

    static let gradeSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "verdict": ["type": "string", "enum": ["correct", "not_natural", "error", "different", "unclear"]],
            "reason": ["type": "string"],
            "corrected": ["type": "string"],
        ],
        "required": ["verdict", "reason", "corrected"],
        "additionalProperties": false,
    ]

    static func grade(original: String, savedFix: String, tone: Tone, answer: String) async throws -> GradeResult {
        let user = "ORIGINAL: \(original)\nSAVED FIX: \(savedFix)\nTONE: \(tone.rawValue)\nANSWER: \(answer)"
        let json = try await send(task: "grade", user: user, schema: gradeSchema,
                                  effort: "medium", maxTokens: 2000, model: gradeModel)
        return try JSONDecoder().decode(GradeResult.self, from: json)
    }

    // MARK: - Practice › Say it naturally

    // Writing the drills and grading them both use Sonnet, like the Redo
    // grader: a wrong grade teaches the wrong thing.
    static let drillSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "drills": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "point": ["type": "string"],
                        "situation": ["type": "string"],
                        "example": ["type": "string"],
                    ],
                    "required": ["point", "situation", "example"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["drills"],
        "additionalProperties": false,
    ]

    /// Writes one drill per weak point. Each point comes with one real
    /// mistake from the journal, so the drill targets exactly that.
    /// (Plain strings, not JournalEntry: the Mac app shares this file but not Journal.swift.)
    static func makeDrills(for points: [(point: String, original: String, corrected: String)]) async throws -> [Drill] {
        let list = points.enumerated().map { i, p in
            "\(i + 1). \(p.point)\n   Their mistake: \(p.original) → fixed: \(p.corrected)"
        }.joined(separator: "\n")
        let json = try await send(task: "drill", user: "Weak points:\n\(list)", schema: drillSchema,
                                  effort: "low", maxTokens: 3000, model: gradeModel)
        return try JSONDecoder().decode(DrillSet.self, from: json).drills
    }

    /// Redo's answer format plus `native` and `tip` (the "Natives often say" line on 对).
    static let drillGradeSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "verdict": ["type": "string", "enum": ["correct", "not_natural", "error", "different", "unclear"]],
            "reason": ["type": "string"],
            "corrected": ["type": "string"],
            "native": ["type": "string"],
            "tip": ["type": "string"],
        ],
        "required": ["verdict", "reason", "corrected", "native", "tip"],
        "additionalProperties": false,
    ]

    /// Grades an answer to a drill. Same verdicts (and GradeResult) as Redo.
    static func gradeDrill(_ drill: Drill, answer: String) async throws -> GradeResult {
        let user = "SITUATION: \(drill.situation)\nPOINT: \(drill.point)\nEXAMPLE: \(drill.example)\nANSWER: \(answer)"
        let json = try await send(task: "drill-grade", user: user, schema: drillGradeSchema,
                                  effort: "medium", maxTokens: 2000, model: gradeModel)
        return try JSONDecoder().decode(GradeResult.self, from: json)
    }

    // MARK: - The actual API call (shared by every request above)

    /// Sends one request through our server (Server/ in the repo) and returns
    /// the JSON text of the answer. The app says WHICH job it wants ("check",
    /// "tag", …); the server adds the prompt for that job and the secret API
    /// key, calls Claude, and passes the reply back unchanged. So the API key
    /// is no longer inside the app, and prompts can change without an update.
    private static func send(task: String, user: String, schema: [String: Any],
                             effort: String, maxTokens: Int, model chosenModel: String? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: Secrets.serverURL + "/claude")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(Secrets.appToken, forHTTPHeaderField: "x-app-token")
        request.setValue(deviceID, forHTTPHeaderField: "x-device-id")
        if shareChecks { request.setValue("1", forHTTPHeaderField: "x-share") }
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        let body: [String: Any] = [
            "task": task,
            "user": user,
            "schema": schema,
            "effort": effort,
            "maxTokens": maxTokens,
            "model": chosenModel ?? model,   // the fast model unless a request picks another
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw CheckError.http(status, String(decoding: data, as: UTF8.self))
        }
        if task == "check" {
            lastCheckID = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-check-id")
        }

        // The reply's `content` is a list of blocks. The JSON answer is in
        // the "text" block (there may also be a "thinking" block to skip).
        struct APIResponse: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let content: [Block]
            let stop_reason: String?
        }
        let api = try JSONDecoder().decode(APIResponse.self, from: data)
        if api.stop_reason == "refusal" {
            throw CheckError.unexpected("The model declined to check this message.")
        }
        if api.stop_reason == "max_tokens" {
            throw CheckError.unexpected("The reply was cut off. Try a shorter message.")
        }
        guard let json = api.content.first(where: { $0.type == "text" })?.text else {
            throw CheckError.unexpected("No answer in the reply.")
        }
        return Data(json.utf8)
    }
}
