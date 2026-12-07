import SwiftUI

// The Mac result window. Same look as the iPhone keyboard (CheckView.swift),
// laid out for a small window: cards, red/green changes, pinyin, speak buttons.
struct ResultView: View {
    @ObservedObject var model: CheckModel
    let onCopy: (String) -> Void
    let onClose: () -> Void
    let onToneChange: () -> Void

    // A light tint of the text color: a lighter gray in dark mode, a slightly
    // darker gray in light mode, so cards always stand out from the window.
    private let cardColor = Color.primary.opacity(0.07)

    var body: some View {
        VStack(spacing: 10) {
            // Casual · Polite · Formal
            Picker("Tone", selection: $model.tone) {
                ForEach(Tone.allCases) { tone in Text(tone.label).tag(tone) }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .frame(width: 240)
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
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.spring(duration: 0.35), value: model.state)
    }

    // MARK: - One look per state

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .checking:
            centeredCard {
                Image(systemName: "ellipsis")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.secondary)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                Text("检查中…").foregroundStyle(.secondary)
                Text(model.original).font(.title3).padding(.top, 4)
            }

        case .unclear:
            centeredCard {
                Image(systemName: "questionmark")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.orange)
                    .frame(width: 50, height: 50)
                    .background(.orange.opacity(0.15), in: Circle())
                Text("看不懂").font(.title3.weight(.semibold))
                Text("Couldn't understand this message. Check what you typed and try again.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text(model.original).font(.title3).padding(.top, 4)
            }

        case .natural:
            // Same compact row as the iPhone: ✓  很自然！ / your message  🔊
            HStack(spacing: 12) {
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.green)
                    .frame(width: 42, height: 42)
                    .background(.green.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("很自然！").font(.headline)
                    Text(model.tone == .casual ? "Sounds natural. Send it." : "Fits a \(model.tone.rawValue) tone. Send it.")
                        .foregroundStyle(.secondary)
                    Text(model.original)
                        .font(.title3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                Spacer()
                speakButton(model.original)
            }
            .padding(14)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 12))
            .appearIn(order: 0)

        case .failed(let message):
            centeredCard {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 24))
                    .foregroundStyle(.red)
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

        case .suggestion(let result):
            suggestion(result)
        }
    }

    private func suggestion(_ result: CheckResult) -> some View {
        let isError = result.verdict == "error"
        let color: Color = isError ? .red : .orange

        return VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(isError ? "有错" : "不太自然",
                          systemImage: isError ? "exclamationmark.triangle.fill" : "lightbulb.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(color.opacity(0.15), in: Capsule())
                    if model.tone != .casual {        // reminder of which tone was used
                        Text(model.tone.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.secondary.opacity(0.15), in: Capsule())
                    }
                    Spacer()
                    speakButton(result.corrected)
                }
                trackedChanges(diffSegments(original: model.original, corrected: result.corrected))
                    .font(sentenceFont(for: result))
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 12))
            .appearIn(order: 0)

            ForEach(Array(result.displayChanges.enumerated()), id: \.element) { index, change in
                changeRow(change)
                    .appearIn(order: index + 1)
            }

            // Same as the iPhone: a slim card when a native would text it exactly like the fix.
            if !result.nativeVersion.isEmpty && result.nativeVersion != result.corrected {
                nativeCard(result.nativeVersion)
                    .appearIn(order: result.displayChanges.count + 1)
            } else if result.nativeVersion == result.corrected {
                nativeSameCard
                    .appearIn(order: result.displayChanges.count + 1)
            }
        }
    }

    // Slim version of the native card: the fix is already how a native would text it.
    private var nativeSameCard: some View {
        HStack(spacing: 8) {
            Label("Native speaker", systemImage: "person.wave.2")
                .foregroundStyle(.secondary)
            Spacer()
            Label("Same as the fix", systemImage: "checkmark")
                .foregroundStyle(.green)
        }
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12))
    }

    // Same rule as the iPhone: long native sentence gets the full width,
    // with the buttons underneath instead of squeezing it into a column.
    @ViewBuilder
    private func nativeCard(_ native: String) -> some View {
        let isLong = native.count > 15
        let text = VStack(alignment: .leading, spacing: 2) {
            Label("Native speaker", systemImage: "person.wave.2")
                .font(.caption).foregroundStyle(.secondary)
            Text(native)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(pinyin(native))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        let buttons = HStack(spacing: 10) {
            speakButton(native)
            Button("Use this") { onCopy(native) }
                .buttonStyle(.bordered)
                .tint(.green)
        }

        Group {
            if isLong {
                VStack(alignment: .leading, spacing: 8) { text; buttons }
            } else {
                HStack(spacing: 10) { text; buttons }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Buttons

    private var buttons: some View {
        HStack {
            if case .suggestion = model.state {
                Text("Return to replace · Esc to close")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)          // Esc
            if case .suggestion(let result) = model.state {
                Button("Replace") { onCopy(result.corrected) }
                    .keyboardShortcut(.defaultAction)     // Return
                    .tint(.green)
            }
        }
        .controlSize(.large)
    }

    // MARK: - Helpers

    private func speakButton(_ text: String) -> some View {
        Button { model.speak(text) } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.footnote)
                .frame(width: 26, height: 26)
                .background(.secondary.opacity(0.15), in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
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
            .foregroundStyle(.secondary)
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
                    charsWithPinyin(change.from, color: .red, size: .long)
                    Image(systemName: "arrow.down").font(.caption).foregroundStyle(.tertiary)
                    charsWithPinyin(change.to, color: .green, size: .long)
                    reason.padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12))
    }

    private func sideBySide(_ change: CheckResult.Change) -> some View {
        HStack(spacing: 6) {
            charsWithPinyin(change.from, color: .red)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
            charsWithPinyin(change.to, color: .green)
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
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func centeredCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 8, content: content)
            .frame(maxWidth: .infinity, minHeight: 140)
            .padding(14)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 12))
    }

    private func trackedChanges(_ segments: [DiffSegment]) -> Text {
        var line = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .same:
                break
            case .removed:
                piece.foregroundColor = .red
                piece.strikethroughStyle = .single
                piece.backgroundColor = .red.opacity(0.15)
            case .added:
                piece.foregroundColor = .green
                piece.backgroundColor = .green.opacity(0.15)
            }
            line += piece
        }
        return Text(line)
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
