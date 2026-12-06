import SwiftUI

// "Redo your mistakes": shows messages you really sent wrong, one at a time.
// You fix each one, and your fix is checked by the same checker as the
// keyboard, so any natural way of fixing it counts, not just one answer.
struct RedoSessionView: View {
    let items: [JournalEntry]
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case answering
        case checking
        case correct
        case notQuite(GradeResult, checked: String)   // still needs a fix; red/green vs the text that was checked
        case unchanged               // they didn't change anything (no API call)
        case different(String)       // a different message, not this one fixed (grader's reason)
        case unclear                 // 看不懂
        case failed(String)          // network or API error
        case answerShown             // they gave up and looked at the answer
    }

    @State private var index = 0
    @State private var answer = ""
    @State private var phase: Phase = .answering
    @State private var correctReason = ""          // what the 对 card explains
    @State private var fixed: Set<Int> = []        // questions fixed without looking at the answer
    @State private var goingBack = false           // which way the slide goes
    // What you'd typed and seen on each question, so Back (and Next again)
    // returns you to exactly where you were instead of starting over.
    private struct Saved { let answer: String; let phase: Phase; let correctReason: String }
    @State private var memory: [Int: Saved] = [:]
    private var rightCount: Int { fixed.count }
    @State private var finished = false
    @FocusState private var answerFocused: Bool

    private var entry: JournalEntry { items[index] }
    private var tone: Tone { Tone(rawValue: entry.tone) ?? .casual }

    var body: some View {
        NavigationStack {
            Group {
                if finished || items.isEmpty { summary } else { question }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !finished && index > 0 {
                        Button { back() } label: { Image(systemName: "chevron.left") }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                if !finished {
                    ToolbarItem(placement: .principal) {
                        Text("\(index + 1) of \(items.count)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { if !items.isEmpty { startItem() } }
    }

    // MARK: - One question

    private var question: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ProgressView(value: Double(index), total: Double(items.count))
                    .animation(.easeInOut(duration: 0.35), value: index)

                Text("Redo your mistake")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 12) {
                // What you originally wrote
                VStack(alignment: .leading, spacing: 6) {
                    Text("You wrote:").font(.caption).foregroundStyle(.secondary)
                    Text(entry.original).font(.title3)
                    Text(instructions).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                // Your fix (starts empty: you write the whole message again)
                TextField("再写一遍…", text: $answer, axis: .vertical)
                    .font(.title3)
                    .focused($answerFocused)
                    .submitLabel(.done)
                    .onSubmit { if canCheck { check() } }
                    // The keyboard's Return key = Check (instead of adding a new line).
                    .onChange(of: answer) { _, text in
                        guard text.contains("\n") else { return }
                        answer = text.replacingOccurrences(of: "\n", with: "")
                        if canCheck { check() }
                    }
                    .disabled(phase == .checking || phase == .correct || phase == .answerShown)
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.blue.opacity(answerFocused ? 0.6 : 0), lineWidth: 1.5))

                feedback
                    .transition(.opacity.combined(with: .move(edge: .bottom)))

                buttons
                }
                // A new id for each question: the old one slides out left, the new one slides in from the right.
                .id(index)
                // Going back slides the other way.
                .transition(.asymmetric(insertion: .move(edge: goingBack ? .leading : .trailing).combined(with: .opacity),
                                        removal: .move(edge: goingBack ? .trailing : .leading).combined(with: .opacity)))
            }
            .padding(16)
            .animation(.spring(duration: 0.35), value: phase)
        }
        .scrollDismissesKeyboard(.interactively)   // drag down to hide the keyboard
    }

    /// Check is allowed when there's text and nothing is already being checked or finished.
    private var canCheck: Bool {
        let busy = phase == .checking || phase == .correct || phase == .answerShown
        return !busy && !answer.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var instructions: String {
        switch tone {
        case .casual: return "Fix it the way a native speaker would text it."
        case .polite: return "Fix it for a polite message, like to a teacher or someone older."
        case .formal: return "Fix it for a formal message, like an email."
        }
    }

    @ViewBuilder
    private var feedback: some View {
        switch phase {
        case .correct:
            FeedbackCard(color: .green, icon: "checkmark.circle.fill", title: "对！") {
                if !correctReason.isEmpty {
                    Text(correctReason).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        case .notQuite(let result, let checked):
            // Same split as the keyboard: a real mistake = 错, just not natural yet = 不太对.
            let isError = result.verdict == "error"
            FeedbackCard(color: isError ? .red : .orange,
                         icon: isError ? "xmark.circle.fill" : "lightbulb.fill",
                         title: isError ? "错" : "不太对") {
                if result.corrected != checked {
                    TrackedChanges(original: checked, corrected: result.corrected).font(.body)
                }
                Text(result.reason).font(.subheadline).foregroundStyle(.secondary)
            }
        case .unchanged:
            FeedbackCard(color: .secondary, icon: "pencil", title: "That's the same as before") {
                Text("Find the mistake and write it again with it fixed.").font(.subheadline).foregroundStyle(.secondary)
            }
        case .different(let reason):
            FeedbackCard(color: .orange, icon: "arrow.uturn.left.circle.fill", title: "换一句了？") {
                Text(reason).font(.subheadline).foregroundStyle(.secondary)
                Text("Rewrite the message above with the mistake fixed.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        case .unclear:
            FeedbackCard(color: .orange, icon: "questionmark.circle.fill", title: "看不懂") {
                Text("Couldn't understand that. Check what you typed.").font(.subheadline).foregroundStyle(.secondary)
            }
        case .failed(let message):
            FeedbackCard(color: .red, icon: "wifi.exclamationmark", title: "Couldn't check") {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        case .answerShown:
            FeedbackCard(color: .blue, icon: "eye.fill", title: "The fix") {
                TrackedChanges(original: entry.original, corrected: entry.corrected).font(.title3)
                ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                    Text(item.reason).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        case .checking:
            CheckingCard()
        case .answering:
            EmptyView()
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch phase {
        case .correct, .answerShown:
            WideButton(title: index + 1 < items.count ? "Next" : "Finish", prominent: true) { next() }
        case .notQuite, .unclear, .unchanged, .different, .failed:
            HStack(spacing: 10) {
                WideButton(title: "Show answer", prominent: false) { showAnswer() }
                WideButton(title: "Check again", prominent: true) { check() }
                    .disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        case .answering:
            HStack(spacing: 10) {
                // Not sure: see the fix (counts as not fixed), then move on.
                WideButton(title: "Not sure", prominent: false) { showAnswer() }
                WideButton(title: "Check", prominent: true) { check() }
                    .disabled(!canCheck)
            }
        case .checking:
            // No buttons while checking: the checking card says what's happening,
            // and with nothing to tap, the answer can't be sent twice.
            EmptyView()
        }
    }

    // MARK: - Actions

    private func startItem() {
        answer = ""
        phase = .answering
        // Wait a moment: the box was disabled a split second ago (after "Next"),
        // and a disabled box ignores focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { answerFocused = true }
    }

    private func showAnswer() {
        guard phase != .checking, phase != .answerShown, phase != .correct else { return }
        fixed.remove(index)
        phase = .answerShown
        answerFocused = false
    }

    private func check() {
        guard canCheck else { return }      // ignore a second tap while it's already checking
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // Same as what you wrote before? No need to ask Claude.
        if text == entry.original.trimmingCharacters(in: .whitespacesAndNewlines) {
            phase = .unchanged
            return
        }
        // Exactly the saved fix? That's right, no need to ask Claude (instant).
        if text == entry.corrected.trimmingCharacters(in: .whitespacesAndNewlines) {
            fixed.insert(index)
            correctReason = entry.items.first?.reason ?? ""
            phase = .correct
            return
        }
        phase = .checking
        answerFocused = false
        Task { @MainActor in
            do {
                // The grader compares your answer with the ORIGINAL message:
                // same meaning? mistake fixed? natural? right tone?
                let result = try await ClaudeClient.grade(original: entry.original, savedFix: entry.corrected,
                                                          tone: tone, answer: text)
                switch result.verdict {
                case "correct":
                    fixed.insert(index)
                    correctReason = result.reason
                    phase = .correct
                case "different": phase = .different(result.reason)
                case "unclear":   phase = .unclear
                default:          phase = .notQuite(result, checked: text)
                }
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func next() {
        // Only move on from a finished question. A second tap on Next lands here
        // after the first one already moved on, so it's ignored.
        guard phase == .correct || phase == .answerShown else { return }
        if index + 1 < items.count {
            go(to: index + 1, back: false)
        } else {
            answerFocused = false
            withAnimation(.easeInOut(duration: 0.3)) { finished = true }
        }
    }

    /// Back to the previous question, just as you left it.
    private func back() {
        guard index > 0, phase != .checking else { return }
        go(to: index - 1, back: true)
    }

    /// Save this question's state, slide to another one, and restore its
    /// state (or start it fresh if you haven't been there yet).
    private func go(to newIndex: Int, back: Bool) {
        memory[index] = Saved(answer: answer, phase: phase, correctReason: correctReason)
        let saved = memory[newIndex]
        answerFocused = false
        goingBack = back
        withAnimation(.easeInOut(duration: 0.35)) {
            index = newIndex
            answer = saved?.answer ?? ""
            phase = saved?.phase ?? .answering
            correctReason = saved?.correctReason ?? ""
        }
        // Bring the keyboard up after the slide, but only if there's still something to answer.
        if phase != .correct && phase != .answerShown {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { answerFocused = true }
        }
    }

    // MARK: - End screen

    private var summary: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: rightCount == items.count ? "star.fill"
                  : rightCount > 0 ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(rightCount == items.count ? .yellow : rightCount > 0 ? .green : .blue)
            Text("\(rightCount) of \(items.count) fixed")
                .font(.title.weight(.semibold))
            Text(rightCount == items.count
                 ? "You fixed every one without looking. 太棒了！"
                 : "Come back and redo them later. Fixing them from memory is what makes them stick.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            WideButton(title: "Done", prominent: true) { dismiss() }
        }
        .padding(24)
    }
}

// MARK: - Small building blocks

/// Shown while the answer is being graded: three dots that pulse one after another.
/// It sits where the result card will appear, so the result just replaces it.
struct CheckingCard: View {
    var text = "Checking your answer"

    var body: some View {
        HStack(spacing: 10) {
            // TimelineView redraws every frame; each dot's brightness follows a wave,
            // a little later than the dot before it.
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        let w = wave(time: t, dot: i)
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 8, height: 8)
                            .opacity(0.25 + 0.75 * w)
                            .scaleEffect(0.8 + 0.3 * w)
                    }
                }
            }
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.blue)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }

    /// How bright a dot is right now, from 0 to 1. One pulse every 1.2 s,
    /// each dot 0.2 s behind the one before it.
    private func wave(time: Double, dot: Int) -> Double {
        let shifted: Double = time - Double(dot) * 0.2
        return (sin(shifted * 2 * Double.pi / 1.2) + 1) / 2
    }
}

struct FeedbackCard<Content: View>: View {
    let color: Color
    let icon: String
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(color)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct WideButton: View {
    let title: String
    let prominent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The colored shape is part of the button and the whole rectangle
            // counts as a tap (before, only the letters of the word did).
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(prominent ? Color.blue : Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 14))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? .white : .primary)
    }
}
