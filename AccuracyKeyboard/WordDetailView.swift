import SwiftUI
import AVFoundation

// Tapping a word under "Words you looked up": a mini dictionary entry built
// for texting, plus every message where you needed that word.
// The explanation comes from Claude the first time, then it's saved (WordNotes).
struct WordDetailView: View {
    @ObservedObject var store: JournalStore
    let point: String               // journal label, e.g. "订 = book / reserve"

    @State private var explanation: WordExplanation?
    @State private var errorText: String?

    // "订 = book / reserve" → "订"
    private var word: String { point.components(separatedBy: " = ").first ?? point }
    private var labelMeaning: String {
        let parts = point.components(separatedBy: " = ")
        return parts.count > 1 ? parts.dropFirst().joined(separator: " = ") : ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header

                if let explanation {
                    // Sections fade in and drift up one after another, like the
                    // keyboard's result cards, instead of popping in all at once.
                    howToUse(explanation)
                        .appearIn(order: 0)
                    if !explanation.examples.isEmpty {
                        examples(explanation).appearIn(order: 1)
                    }
                    if let watch = explanation.watchOut.first {
                        watchOut(watch).appearIn(order: 2)
                    }
                } else if let errorText {
                    errorCard(errorText)
                } else {
                    loadingCard
                        .transition(.opacity)
                }

                fromYourMessages
            }
            .padding(20)
        }
        .pageStyle()
        .navigationTitle(word)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        errorText = nil
        do {
            let loaded = try await WordNotes.explanation(for: point)
            withAnimation(.easeOut(duration: 0.25)) { explanation = loaded }   // loading card fades out
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(word).font(.system(size: 44, weight: .semibold))
                Text(pinyin(word)).font(.title3).foregroundStyle(Theme.mutedInk)
                Text(explanation?.meaning ?? labelMeaning)
                    .font(.headline)
                    .foregroundStyle(Theme.mutedInk)
            }
            Spacer()
            SpeakButton(text: word)
        }
        .padding(.bottom, 8)
    }

    private func howToUse(_ e: WordExplanation) -> some View {
        TitledSection(title: "How to use it") {
            Text(e.howToUse)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if !e.pairings.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(e.pairings, id: \.self) { pairing in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(pairing).font(.subheadline.weight(.medium))
                            Text(pinyin(pairing)).font(.caption2).foregroundStyle(Theme.mutedInk)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func examples(_ e: WordExplanation) -> some View {
        TitledSection(title: "Example texts") {
            ForEach(Array(e.examples.enumerated()), id: \.offset) { index, example in
                if index > 0 { Divider() }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(example.chinese.chinesePunctuation).font(.body)
                        Text(pinyin(example.chinese)).font(.caption).foregroundStyle(Theme.mutedInk)
                        Text(example.english).font(.caption).italic().foregroundStyle(Theme.mutedInk)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    SpeakButton(text: example.chinese, small: true)
                }
            }
        }
    }

    private func watchOut(_ w: WordExplanation.WatchOut) -> some View {
        TitledSection(title: "Watch out") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(w.word).font(.title3.weight(.semibold))
                Text(pinyin(w.word)).font(.subheadline).foregroundStyle(Theme.mutedInk)
                Text(w.meaning).font(.subheadline).foregroundStyle(Theme.mutedInk)
            }
            Text(w.note)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var fromYourMessages: some View {
        let examples = store.examples(of: point)
        if !examples.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("From your messages · \(examples.count)")
                    .font(.headline)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                ForEach(examples) { entry in
                    NavigationLink {
                        EntryDetailView(store: store, entry: entry)
                    } label: {
                        EntryRow(entry: entry)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Getting the explanation…").foregroundStyle(Theme.mutedInk)
        }
        .frame(maxWidth: .infinity, minHeight: 80)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 10))
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 8) {
            Text("Couldn't load the explanation.").font(.subheadline.weight(.medium))
            Text(message).font(.caption).foregroundStyle(Theme.mutedInk).multilineTextAlignment(.center)
            Button("Try again") { Task { await load() } }
        }
        .frame(maxWidth: .infinity)
        .softCard()
    }
}

// A titled part of the page, with a thin line on top.
struct TitledSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        RuledRow {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content
            }
        }
    }
}

// 🔊 Reads Chinese aloud with the iPhone's Mandarin voice (offline).
struct SpeakButton: View {
    let text: String
    var small = false

    var body: some View {
        Button { Speaker.shared.speak(text) } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(small ? .caption : .body)
                .frame(width: small ? 30 : 42, height: small ? 30 : 42)
                .background(Theme.fill, in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.mutedInk)
        .accessibilityLabel("Play pronunciation")
    }
}

final class Speaker {
    static let shared = Speaker()
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
    }
}

extension String {
    /// "订了吗?" → "订了吗？": the model sometimes uses English punctuation
    /// in Chinese sentences, so swap it for the Chinese (full-width) version.
    var chinesePunctuation: String {
        guard containsChinese(self) else { return self }
        let swaps: [Character: Character] = ["?": "？", "!": "！", ",": "，", ":": "：", ";": "；"]
        return String(self.map { swaps[$0] ?? $0 })
    }
}

// Fades a view in and drifts it up a few points, `order` 0, 1, 2… one after
// another. Same as the keyboard's result cards (CheckView.swift).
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
