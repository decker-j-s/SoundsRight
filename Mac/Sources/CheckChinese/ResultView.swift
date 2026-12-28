import SwiftUI

// The Mac result window. Same look as the iPhone keyboard (CheckView.swift),
// laid out for a small window: cards, red/green changes, pinyin, speak buttons.
struct ResultView: View {
    @ObservedObject var model: CheckModel
    let onCopy: (String) -> Void
    let onClose: () -> Void
    let onToneChange: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            // Casual · Polite · Formal
            Picker("Tone", selection: $model.tone) {
                ForEach(Tone.allCases) { tone in Text(tone.label).tag(tone) }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .frame(width: 240, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: model.tone) { onToneChange() }

            content
                .frame(maxWidth: .infinity)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            buttons
        }
        .padding(14)
        .padding(.top, 18)   // room for the transparent title bar
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .pageStyle()
        .animation(.spring(duration: 0.35), value: model.state)
        .animation(.easeOut(duration: 0.2), value: model.feedback)
    }

    // MARK: - One look per state

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .checking:
            centeredCard {
                Image(systemName: "ellipsis")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.mutedInk)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                Text("检查中…").foregroundStyle(Theme.mutedInk)
                Text(model.original).font(.title3).padding(.top, 4)
            }

        case .unclear:
            centeredCard {
                Image(systemName: "questionmark")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.almost)
                Text("看不懂").font(.title3.weight(.semibold))
                Text("Couldn't understand this message. Check what you typed and try again.")
                    .foregroundStyle(Theme.mutedInk)
                    .multilineTextAlignment(.center)
                Text(model.original).font(.title3).padding(.top, 4)
            }

        case .natural:
            // Same compact row as the iPhone: ✓  很自然！ / your message  🔊
            HStack(spacing: 12) {
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.right)
                VStack(alignment: .leading, spacing: 2) {
                    Text("很自然！").font(.headline)
                    Text(naturalNote)
                        .foregroundStyle(Theme.mutedInk)
                    Text(model.original)
                        .font(.title3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                Spacer()
                if model.canRate { ThumbsDownButton(feedback: model.feedback, first: .missed, size: 26, onRate: model.rate) }
                speakButton(model.original)
            }
            .padding(.vertical, 14)
            .appearIn(order: 0)

        case .failed(let message):
            centeredCard {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.ink)     // red is only for wrong Chinese
                Text(message)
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
                    if model.canRate { ThumbsDownButton(feedback: model.feedback, first: .wrong, size: 26, onRate: model.rate) }
                    speakButton(result.corrected)
                }
                TrackedChanges(original: model.original, corrected: result.corrected)
                    .font(sentenceFont(for: result))
                    .textSelection(.enabled)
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
        .padding(.horizontal, 2)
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

    // Same rule as the iPhone: long native sentence gets the full width,
    // with the buttons underneath instead of squeezing it into a column.
    @ViewBuilder
    private func nativeRow(_ native: String) -> some View {
        let isLong = native.count > 15
        let text = VStack(alignment: .leading, spacing: 2) {
            Label("Native speaker", systemImage: "person.wave.2")
                .font(.caption).foregroundStyle(Theme.mutedInk)
            Text(native)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(pinyin(native))
                .font(.caption)
                .foregroundStyle(Theme.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        let buttons = HStack(spacing: 10) {
            speakButton(native)
            Button("Use this") { onCopy(native) }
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

    // MARK: - Buttons

    private var buttons: some View {
        HStack {
            if case .suggestion = model.state {
                Text("Return to replace · Esc to close")
                    .font(.caption)
                    .foregroundStyle(Theme.mutedInk)
            }
            Spacer()
            Button(action: onClose) { Text("Close").padding(.horizontal, 16).padding(.vertical, 7) }
                .buttonStyle(KeyStyle())
                .keyboardShortcut(.cancelAction)          // Esc
            if case .suggestion(let result) = model.state {
                Button { onCopy(result.corrected) } label: {
                    Text("Replace").padding(.horizontal, 16).padding(.vertical, 7)
                }
                .buttonStyle(KeyStyle(filled: true))
                .keyboardShortcut(.defaultAction)         // Return
            }
        }
        .font(.body.weight(.medium))
    }

    // MARK: - Helpers

    private func speakButton(_ text: String) -> some View {
        Button { model.speak(text) } label: {
            Image(systemName: "speaker.wave.2.fill")
                .roundIcon(size: 26)
        }
        .buttonStyle(.plain)
        .help("Play pronunciation")
    }

    // Same rules as the iPhone (CheckView.swift): smaller sentence when long,
    // and change cards laid out by size (Change.size in CheckResult.swift).
    private func sentenceFont(for result: CheckResult) -> Font {
        let length = max(model.original.count, result.corrected.count)
        if length <= 20 { return .title2 }
        if length <= 45 { return .title3 }
        return .body
    }

    @ViewBuilder
    private func changeRow(_ change: CheckResult.Change) -> some View {
        let reason = Text(change.reason)
            .font(.callout)
            .foregroundStyle(Theme.mutedInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

        Group {
            switch change.size {
            case .tiny:
                HStack(spacing: 10) { sideBySide(change); reason }
            case .medium:
                VStack(alignment: .leading, spacing: 6) { sideBySide(change); reason }
            case .long:
                VStack(alignment: .leading, spacing: 4) {
                    charsWithPinyin(change.from, color: Theme.wrong, size: .long)
                    Image(systemName: "arrow.down").font(.caption).foregroundStyle(Theme.mutedInk)
                    charsWithPinyin(change.to, color: Theme.right, size: .long)
                    reason.padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sideBySide(_ change: CheckResult.Change) -> some View {
        HStack(spacing: 6) {
            charsWithPinyin(change.from, color: Theme.wrong)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.mutedInk)
            charsWithPinyin(change.to, color: Theme.right)
        }
        .fixedSize()
    }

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

    private func centeredCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 8, content: content)
            .frame(maxWidth: .infinity, minHeight: 140)
            .padding(14)
    }
}

// Same as the iPhone (CheckView.swift): cards fade in and drift up one after
// another, so a result appears as a quick reveal instead of all at once.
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
