import SwiftUI

// "Say it naturally": an English situation built around one of your weak
// points; you text it in Chinese and Sonnet grades it (drill-grade-prompt.md).
// Works like Redo (same cards, Back/Next, score), but the drills are written
// fresh each time from your journal (drill-prompt.md), so it starts with a
// short "writing your drills" wait.
struct DrillSessionView: View {
    let points: [(point: String, original: String, corrected: String)]
    @Environment(\.dismiss) private var dismiss

    private enum Loading: Equatable {
        case writing
        case failed(String)
        case ready
    }

    private enum Phase: Equatable {
        case answering
        case checking
        case correct(String, native: String, tip: String)   // reason; more native version + why (empty if already native)
        case notQuite(GradeResult, checked: String)   // red/green vs the text that was checked
        case different(String)                        // doesn't answer the situation
        case unclear                                  // 看不懂
        case failed(String)                           // network or API error
        case answerShown                              // Not sure → see the example
    }

    @State private var loading: Loading = .writing
    @State private var drills: [Drill] = []
    @State private var index = 0
    @State private var answer = ""
    @State private var phase: Phase = .answering
    @State private var right: Set<Int> = []           // answered right without looking
    @State private var goingBack = false
    private struct Saved { let answer: String; let phase: Phase }
    @State private var memory: [Int: Saved] = [:]
    @State private var finished = false
    @FocusState private var answerFocused: Bool

    private var drill: Drill { drills[index] }

    var body: some View {
        NavigationStack {
            Group {
                switch loading {
                case .writing:
                    VStack { Spacer(); CheckingCard(text: "Writing your drills"); Spacer() }.padding(24)
                case .failed(let message):
                    VStack(spacing: 14) {
                        Spacer()
                        FeedbackCard(color: Theme.ink, icon: "wifi.exclamationmark", title: "Couldn't make drills") {
                            Text(message).font(.caption).foregroundStyle(Theme.mutedInk)
                        }
                        WideButton(title: "Try again", prominent: true) { Task { await load() } }
                        Spacer()
                    }
                    .padding(24)
                case .ready:
                    if finished || drills.isEmpty { summary } else { question }
                }
            }
            .pageStyle()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if loading == .ready && !finished && index > 0 {
                        Button { back() } label: { Image(systemName: "chevron.left") }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                if loading == .ready && !finished && !drills.isEmpty {
                    ToolbarItem(placement: .principal) {
                        Text("\(index + 1) of \(drills.count)").font(.subheadline).foregroundStyle(Theme.mutedInk)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(Theme.ink)
        .task { await load() }
    }

    // MARK: - Writing the drills

    private func load() async {
        loading = .writing
        do {
            drills = try await ClaudeClient.makeDrills(for: points)
            loading = .ready
            startItem()
        } catch {
            loading = .failed(error.localizedDescription)
        }
    }

    // MARK: - One drill

    private var question: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ProgressView(value: Double(index), total: Double(drills.count))
                    .animation(.easeInOut(duration: 0.35), value: index)

                Text("Say it naturally")
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedInk)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 18) {
                    // The situation, with the weak point it practices
                    VStack(alignment: .leading, spacing: 8) {
                        Text(drill.point.capitalizedFirst)
                            .font(.footnote)
                            .foregroundStyle(Theme.mutedInk)
                        Text(drill.situation).font(.title3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    TextField("用中文写…", text: $answer, axis: .vertical)
                        .font(.title2)
                        .focused($answerFocused)
                        .submitLabel(.done)
                        .onSubmit { if canCheck { check() } }
                        // Return = Check (instead of a new line), same as Redo.
                        .onChange(of: answer) { _, text in
                            guard text.contains("\n") else { return }
                            answer = text.replacingOccurrences(of: "\n", with: "")
                            if canCheck { check() }
                        }
                        .disabled(isLocked)
                        .modifier(WritingLine(active: answerFocused))

                    feedback
                        .transition(.opacity.combined(with: .move(edge: .bottom)))

                    buttons
                }
                .id(index)
                .transition(.asymmetric(insertion: .move(edge: goingBack ? .leading : .trailing).combined(with: .opacity),
                                        removal: .move(edge: goingBack ? .trailing : .leading).combined(with: .opacity)))
            }
            .padding(20)
            .animation(.spring(duration: 0.35), value: phase)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Finished or busy: the box can't be edited and Check does nothing.
    private var isLocked: Bool {
        switch phase {
        case .checking, .correct, .answerShown: return true
        default: return false
        }
    }

    /// This drill is finished (right, or they looked at the answer).
    private var isDone: Bool {
        switch phase {
        case .correct, .answerShown: return true
        default: return false
        }
    }

    private var canCheck: Bool {
        !isLocked && !answer.trimmingCharacters(in: .whitespaces).isEmpty
    }

    @ViewBuilder
    private var feedback: some View {
        switch phase {
        case .correct(let reason, let native, let tip):
            FeedbackCard(color: Theme.right, icon: "checkmark.circle.fill", title: "对！") {
                if !reason.isEmpty {
                    Text(reason).font(.subheadline).foregroundStyle(Theme.mutedInk)
                }
                if !native.isEmpty && !sameText(native, answer) {
                    // Correct, but a native would usually text it differently.
                    Text("Natives often say: \(native)").font(.subheadline.weight(.medium))
                    if !tip.isEmpty {
                        Text(tip).font(.subheadline).foregroundStyle(Theme.mutedInk)
                    }
                } else if !sameText(drill.example, answer) {
                    Text("Another way to say it: \(drill.example)").font(.subheadline).foregroundStyle(Theme.mutedInk)
                }
            }
        case .notQuite(let result, let checked):
            let isError = result.verdict == "error"
            FeedbackCard(color: isError ? Theme.wrong : Theme.almost,
                         icon: isError ? "xmark.circle.fill" : "lightbulb.fill",
                         title: isError ? "错" : "不太对") {
                if result.corrected != checked {
                    TrackedChanges(original: checked, corrected: result.corrected).font(.body)
                }
                Text(result.reason).font(.subheadline).foregroundStyle(Theme.mutedInk)
            }
        case .different(let reason):
            FeedbackCard(color: Theme.almost, icon: "arrow.uturn.left.circle.fill", title: "换一句了？") {
                Text(reason).font(.subheadline).foregroundStyle(Theme.mutedInk)
                Text("Text what the situation above asks for.").font(.subheadline).foregroundStyle(Theme.mutedInk)
            }
        case .unclear:
            FeedbackCard(color: Theme.almost, icon: "questionmark.circle.fill", title: "看不懂") {
                Text("Couldn't understand that. Check what you typed.").font(.subheadline).foregroundStyle(Theme.mutedInk)
            }
        case .failed(let message):
            FeedbackCard(color: Theme.ink, icon: "wifi.exclamationmark", title: "Couldn't check") {
                Text(message).font(.caption).foregroundStyle(Theme.mutedInk)
            }
        case .answerShown:
            FeedbackCard(color: Theme.ink, icon: "eye.fill", title: "One way to say it") {
                Text(drill.example).font(.title3)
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
            WideButton(title: index + 1 < drills.count ? "Next" : "Finish", prominent: true) { next() }
        case .notQuite, .unclear, .different, .failed:
            HStack(spacing: 10) {
                WideButton(title: "Show answer", prominent: false) { showAnswer() }
                WideButton(title: "Check again", prominent: true) { check() }
                    .disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        case .answering:
            HStack(spacing: 10) {
                WideButton(title: "Not sure", prominent: false) { showAnswer() }
                WideButton(title: "Check", prominent: true) { check() }
                    .disabled(!canCheck)
            }
        case .checking:
            EmptyView()   // nothing to tap, so the answer can't be sent twice
        }
    }

    // MARK: - Actions

    private func sameText(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines) == b.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func startItem() {
        answer = ""
        phase = .answering
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { answerFocused = true }
    }

    private func showAnswer() {
        guard !isLocked else { return }
        right.remove(index)
        phase = .answerShown
        answerFocused = false
    }

    private func check() {
        guard canCheck else { return }
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // Exactly the example? Right, no need to ask Claude.
        if sameText(text, drill.example) {
            right.insert(index)
            phase = .correct("", native: "", tip: "")
            return
        }
        phase = .checking
        answerFocused = false
        Task { @MainActor in
            do {
                let result = try await ClaudeClient.gradeDrill(drill, answer: text)
                switch result.verdict {
                case "correct":
                    right.insert(index)
                    phase = .correct(result.reason, native: result.native ?? "", tip: result.tip ?? "")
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
        guard isDone else { return }   // a second tap on Next is ignored
        if index + 1 < drills.count {
            go(to: index + 1, back: false)
        } else {
            answerFocused = false
            withAnimation(.easeInOut(duration: 0.3)) { finished = true }
        }
    }

    private func back() {
        guard index > 0, phase != .checking else { return }
        go(to: index - 1, back: true)
    }

    private func go(to newIndex: Int, back: Bool) {
        memory[index] = Saved(answer: answer, phase: phase)
        let saved = memory[newIndex]
        answerFocused = false
        goingBack = back
        withAnimation(.easeInOut(duration: 0.35)) {
            index = newIndex
            answer = saved?.answer ?? ""
            phase = saved?.phase ?? .answering
        }
        if !isLocked {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { answerFocused = true }
        }
    }

    // MARK: - End screen

    private var summary: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: right.count == drills.count ? "star.fill"
                  : right.count > 0 ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(right.count > 0 ? Theme.right : Theme.mutedInk)
            Text("\(right.count) of \(drills.count) right")
                .font(Theme.heading(.title))
            Text(right.count == drills.count
                 ? "Every one right without looking. 太棒了！"
                 : "Each round has new situations, so come back and try again.")
                .font(.subheadline)
                .foregroundStyle(Theme.mutedInk)
                .multilineTextAlignment(.center)
            Spacer()
            WideButton(title: "Done", prominent: true) { dismiss() }
        }
        .padding(24)
    }
}

struct DrillSession: Identifiable {
    let id = UUID()
    let points: [(point: String, original: String, corrected: String)]
}
