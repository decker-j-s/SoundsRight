import SwiftUI
import Combine       // provides ObservableObject and @Published
import AVFoundation  // the iPhone's built-in text-to-speech

// Everything the keyboard shows. SwiftUI redraws the view automatically
// whenever one of the @Published values in KeyboardModel changes.
final class KeyboardModel: ObservableObject {
    // `Equatable` lets SwiftUI tell when the state changed, so it knows
    // when to animate and when to buzz.
    enum State: Equatable {
        case idle
        case checking
        case natural
        case unclear                      // the model couldn't tell what the message means
        case suggestion(CheckResult)
        case replaced(previous: String)   // after Replace; `previous` is what Undo restores
        case failed(String)
    }

    @Published var state: State = .idle
    var original = ""   // the message as it was when the user tapped Check

    // Casual / Polite / Formal. Saved on the phone so it stays picked
    // next time you open the keyboard (`didSet` runs every time it changes).
    @Published var tone: Tone = Tone(rawValue: UserDefaults.standard.string(forKey: "tone") ?? "") ?? .casual {
        didSet { UserDefaults.standard.set(tone.rawValue, forKey: "tone") }
    }

    // The 👎 on the result that's showing (nil = not tapped). `canRate` is false
    // when the check wasn't saved (sharing is off): then there's nothing on the
    // server to mark, so no 👎 shows.
    @Published private(set) var feedback: Feedback?
    @Published private(set) var canRate = false

    // The user tapped 👎, picked a reason, or took it back (nil).
    func rate(_ new: Feedback?) {
        feedback = new
        ClaudeClient.reportFeedback(new?.rawValue)
    }

    // Call before showing a new result, so it starts without a 👎.
    func startRating() {
        feedback = nil
        canRate = ClaudeClient.lastCheckID != nil
    }

    // Kept here (not inside `speak`) so it isn't thrown away mid-sentence.
    private let speaker = AVSpeechSynthesizer()

    // Reads Chinese text aloud with a Mandarin voice. Works offline.
    func speak(_ text: String) {
        speaker.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9   // a touch slower for learning
        speaker.speak(utterance)
    }
}

struct CheckView: View {
    @ObservedObject var model: KeyboardModel
    let showGlobe: Bool
    let onGlobe: () -> Void
    let onCheck: () -> Void
    let onReplace: (String) -> Void   // swap in corrected (or native) text
    let onUndo: (String) -> Void      // put back what the user had typed
    let onToneChange: () -> Void      // re-check when the tone switch changes
    let onHeight: (CGFloat) -> Void   // the measured height everything needs

    var body: some View {
        VStack(spacing: 8) {
            // Casual · Polite · Formal (small: you don't change it often)
            Picker("Tone", selection: $model.tone) {
                ForEach(Tone.allCases) { tone in Text(tone.label).tag(tone) }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .onChange(of: model.tone) { onToneChange() }
            .measureHeight("picker")

            if model.state == .checking {
                // Drawn outside the ScrollView with a plain fade: inside it, with
                // the slide-in, the pulsing dots' animation didn't start on device.
                checkingCard
                    .transition(.opacity)
            } else {
                ScrollView {
                    content
                        .frame(maxWidth: .infinity)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        // A new `id` per state makes SwiftUI treat each result as a
                        // fresh view, so the transition above plays every time.
                        .id(stateID)
                        // Measure the real height of the stacked cards, tagged with
                        // this state so a result that's fading out isn't counted.
                        .measureHeight("content-\(stateID)")
                }
            }
            buttons
                .measureHeight("buttons")
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 6)
        // No background here: iOS draws its own gray around every keyboard,
        // and a second color inside it looked like a box in a box.
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
        // Add up the measured pieces and tell the keyboard how tall to be,
        // so cards stack right up to the Check button with no gap.
        .onPreferenceChange(HeightsKey.self) { heights in
            guard let content = heights["content-\(stateID)"],
                  let picker = heights["picker"], let buttons = heights["buttons"] else { return }
            // top padding + switch + gap + cards + gap + buttons + bottom padding
            onHeight(10 + picker + 8 + content + 8 + buttons + 6)
        }
        .animation(.spring(duration: 0.35), value: model.state)
        .animation(.easeOut(duration: 0.2), value: model.feedback)
        // A small vibration when a result arrives.
        .sensoryFeedback(trigger: model.state) { _, new in
            switch new {
            case .natural: return .success
            case .suggestion, .unclear: return .warning
            case .failed: return .error
            default: return nil
            }
        }
    }

    // "检查中…" with pulsing dots. Fills the (normal, checking-sized) space.
    private var checkingCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "ellipsis")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.mutedInk)
                .symbolEffect(.variableColor.iterative, options: .repeating)
            Text("检查中…")
                .font(.subheadline)
                .foregroundStyle(Theme.mutedInk)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardBackground()
    }

    private var stateID: String {
        switch model.state {
        case .idle: return "idle"
        case .checking: return "checking"
        case .natural: return "natural"
        case .unclear: return "unclear"
        case .suggestion(let r): return "suggestion-\(r.corrected)"
        case .replaced: return "replaced"
        case .failed(let m): return "failed-\(m)"
        }
    }

    // MARK: - The main area, one look per state

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            centeredCard {
                Image(systemName: "text.bubble")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.mutedInk)
                Text("Type with the Chinese keyboard,\nthen come back and tap Check.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedInk)
                    .multilineTextAlignment(.center)
            }

        case .checking:
            centeredCard {
                // An SF Symbol with a built-in "pulsing dots" animation.
                Image(systemName: "ellipsis")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Theme.mutedInk)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                Text("检查中…")
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedInk)
            }

        case .unclear:
            centeredCard {
                Image(systemName: "questionmark")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Theme.almost)
                    .transition(.scale)
                Text("看不懂")
                    .font(.title3.weight(.semibold))
                Text("Couldn't understand this message.\nCheck what you typed and try again.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedInk)
                    .multilineTextAlignment(.center)
            }

        case .natural:
            // One compact row: ✓  很自然！ / Sounds natural …  🔊
            HStack(spacing: 12) {
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.right)
                    .transition(.scale)
                VStack(alignment: .leading, spacing: 2) {
                    Text("很自然！")
                        .font(.headline)
                    Text(naturalNote)
                        .font(.subheadline)
                        .foregroundStyle(Theme.mutedInk)
                }
                Spacer()
                if model.canRate { ThumbsDownButton(feedback: model.feedback, first: .missed, size: 30, onRate: model.rate) }
                speakButton(model.original)
            }
            .padding(14)
            .cardBackground()
            .appearIn(order: 0)

        case .replaced:
            centeredCard {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.right)
                Text("已替换")
                    .font(.title3.weight(.semibold))
                Text("Tap Undo to bring back what you wrote.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedInk)
            }

        case .failed(let message):
            centeredCard {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.ink)     // red is only for wrong Chinese
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedInk)
                    .multilineTextAlignment(.center)
            }

        case .suggestion(let result):
            suggestion(result)
        }
    }

    // The small line under 很自然！, or a thank-you after a 👎.
    private var naturalNote: String {
        if model.feedback != nil { return "Thanks, marked as wrong." }
        return model.tone == .casual ? "Sounds natural. Send it." : "Fits a \(model.tone.rawValue) tone. Send it."
    }

    private func suggestion(_ result: CheckResult) -> some View {
        let isError = result.verdict == "error"
        let last = result.displayChanges.count + 1

        // One sheet: your message marked up, then each change, then the native version.
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(isError ? "有错" : "不太自然")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isError ? Theme.wrong : Theme.almost)
                    if model.tone != .casual {        // reminder of which tone was used
                        Text(model.tone.label)
                            .font(.caption)
                            .foregroundStyle(Theme.mutedInk)
                    }
                    Spacer()
                    if model.canRate { ThumbsDownButton(feedback: model.feedback, first: .wrong, size: 30, onRate: model.rate) }
                    speakButton(result.corrected)
                }
                TrackedChanges(original: model.original, corrected: result.corrected)
                    .font(sentenceFont(for: result))
                    .fixedSize(horizontal: false, vertical: true)
                if model.feedback != nil { FeedbackReasons(feedback: model.feedback, onRate: model.rate) }
            }
            .padding(.vertical, 12)

            // One row per change: 不 bù → 没 méi + the reason
            ForEach(Array(result.displayChanges.enumerated()), id: \.element) { index, change in
                row(order: index + 1) { changeRow(change) }
            }

            // How a native speaker might say it, with buttons to hear it or send it instead.
            // If a native would text it exactly like the fix, a slim row says so
            // (otherwise the missing row looked like something didn't load).
            if !result.nativeVersion.isEmpty && result.nativeVersion != result.corrected {
                row(order: last) { nativeRow(result.nativeVersion) }
            } else if result.nativeVersion == result.corrected {
                row(order: last) { nativeSameRow }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .cardBackground()
        .appearIn(order: 0)
    }

    /// One part of the sheet: a thin line on top.
    private func row<Content: View>(order: Int, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
        }
        .appearIn(order: order)
    }

    // How a native speaker might say it, with buttons to hear it or send it instead.
    // Short sentence: buttons beside it. Long sentence: the text gets the full
    // width and the buttons go underneath, so it doesn't turn into a thin column.
    @ViewBuilder
    private func nativeRow(_ native: String) -> some View {
        let isLong = native.count > 15
        let text = VStack(alignment: .leading, spacing: 2) {
            Label("Native speaker", systemImage: "person.wave.2")
                .font(.caption)
                .foregroundStyle(Theme.mutedInk)
            Text(native)
                .font(isLong ? .callout : .body)
                .fixedSize(horizontal: false, vertical: true)
            Text(pinyin(native))
                .font(.caption2)
                .foregroundStyle(Theme.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        let buttons = HStack(spacing: 10) {
            speakButton(native)
            Button("Use this") { onReplace(native) }
                .buttonStyle(OutlineStyle())
        }

        Group {
            if isLong {
                VStack(alignment: .leading, spacing: 8) { text; buttons }
            } else {
                HStack(spacing: 10) { text; buttons }
            }
        }
    }

    // Slim version of the native row: the fix is already how a native would text it.
    private var nativeSameRow: some View {
        HStack(spacing: 8) {
            Label("Native speaker", systemImage: "person.wave.2")
                .foregroundStyle(Theme.mutedInk)
            Spacer()
            Label("Same as the fix", systemImage: "checkmark")
                .foregroundStyle(Theme.right)
        }
        .font(.caption)
    }

    // The main sentence gets smaller as the message gets longer, so a long
    // correction stays readable instead of becoming a wall of big text.
    private func sentenceFont(for result: CheckResult) -> Font {
        let length = max(model.original.count, result.corrected.count)
        if length <= 20 { return .title2 }
        if length <= 45 { return .title3 }
        return .body
    }

    // One card per change, laid out by size (see Change.size in CheckResult.swift).
    @ViewBuilder
    private func changeRow(_ change: CheckResult.Change) -> some View {
        let reason = Text(change.reason)
            .font(.footnote)
            .foregroundStyle(Theme.mutedInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

        Group {
            switch change.size {
            case .tiny:      // 不 → 没   reason beside it
                HStack(spacing: 10) {
                    sideBySide(change)
                    reason
                }
            case .medium:    // 去中国在明年 → 明年去中国, reason below
                VStack(alignment: .leading, spacing: 6) {
                    sideBySide(change)
                    reason
                }
            case .long:      // long English phrase: stacked so everything wraps
                VStack(alignment: .leading, spacing: 4) {
                    charsWithPinyin(change.from, color: Theme.wrong, size: .long)
                    Image(systemName: "arrow.down")
                        .font(.caption)
                        .foregroundStyle(Theme.mutedInk)
                    charsWithPinyin(change.to, color: Theme.right, size: .long)
                    reason.padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Old → new on one line (only used when both are short).
    private func sideBySide(_ change: CheckResult.Change) -> some View {
        HStack(spacing: 6) {
            charsWithPinyin(change.from, color: Theme.wrong)
            Image(systemName: "arrow.right")
                .font(.caption)
                .foregroundStyle(Theme.mutedInk)
            charsWithPinyin(change.to, color: Theme.right)
        }
        .fixedSize()
    }

    // Characters with pinyin underneath. "—" if nothing was there.
    // Long text uses a smaller font, left-aligned, and is allowed to wrap.
    private func charsWithPinyin(_ text: String, color: Color,
                                 size: CheckResult.Change.Size = .tiny) -> some View {
        let isLong = size == .long
        return VStack(alignment: isLong ? .leading : .center, spacing: 1) {
            Text(text.isEmpty ? "—" : text)
                .font(isLong ? .body.weight(.medium) : .title3.weight(.medium))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            if containsChinese(text) {   // no pinyin under English like "sign up"
                Text(pinyin(text))
                    .font(.caption2)
                    .foregroundStyle(Theme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Buttons

    private var buttons: some View {
        HStack(spacing: 8) {
            if showGlobe {
                Button(action: onGlobe) {
                    Image(systemName: "globe")
                        .frame(width: 44, height: 42)
                }
                .buttonStyle(KeyStyle())
            }

            Button(action: onCheck) {
                Text("Check")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(KeyStyle())
            .disabled(model.state == .checking)

            if case .suggestion(let result) = model.state {
                Button { onReplace(result.corrected) } label: {
                    Text("Replace")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(KeyStyle(filled: true))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if case .replaced(let previous) = model.state {
                Button { onUndo(previous) } label: {
                    Text("Undo")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(KeyStyle())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .font(.body.weight(.medium))
    }

    // MARK: - Helpers

    // Small round 🔊 button that reads `text` aloud.
    private func speakButton(_ text: String) -> some View {
        Button { model.speak(text) } label: {
            Image(systemName: "speaker.wave.2.fill")
                .roundIcon(size: 30)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play pronunciation")
    }

    // A rounded card with its contents stacked and centered.
    private func centeredCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 8, content: content)
            .frame(maxWidth: .infinity, minHeight: 96)   // compact: no big empty box
            .padding(14)
            .cardBackground()
    }
}

// Measuring helpers: each tagged piece reports its real height up to
// CheckView, which adds them up (see onPreferenceChange in `body`).
struct HeightsKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func measureHeight(_ name: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: HeightsKey.self, value: [name: proxy.size.height])
        })
    }
}

// Cards fade in and drift up a few points, one after another (`order` 0, 1, 2…),
// so a result appears as a quick, smooth reveal instead of all at once.
// Only animates our own content; the keyboard's size isn't touched.
struct AppearIn: ViewModifier {
    let order: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 10)
            .onAppear {
                withAnimation(.easeOut(duration: 0.3).delay(0.05 + Double(order) * 0.07)) {
                    shown = true
                }
            }
    }
}

extension View {
    func appearIn(order: Int) -> some View { modifier(AppearIn(order: order)) }
}
