import SwiftUI

// The Journal tab answers one question: what do I keep getting wrong?
// Your top mistake with a way to practice it, your last few corrections, and
// two links to everything else (All mistakes, Words).
struct JournalView: View {
    @ObservedObject var store: JournalStore
    @State private var showSettings = false
    @State private var practice: RedoSession?     // the open "Practice this" session

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    header
                    if store.entries.isEmpty {
                        emptyState
                    } else {
                        if let top = store.patterns.first { topMistake(top) }
                        recentSection
                        links
                    }
                }
                .padding(20)
            }
            .pageStyle()
            .navigationTitle("Journal")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showSettings) { SettingsView(store: store) }
            .fullScreenCover(item: $practice) { RedoSessionView(items: $0.items) }
            .toolbar {
                // Hides the small system title: the page has its own (header).
                ToolbarItem(placement: .principal) { Text("").accessibilityHidden(true) }
                // Settings: keyboard status, the sharing switch, export, Delete my data.
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .tint(Theme.ink)
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Journal")
                .font(Theme.heading(.largeTitle))
                .accessibilityAddTraits(.isHeader)
            if !store.entries.isEmpty {
                let count = store.recentCount
                Text("\(count) correction\(count == 1 ? "" : "s") in the last 30 days")
                    .font(.footnote)
                    .foregroundStyle(Theme.mutedInk)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "book.closed")
                .font(.system(size: 40))
                .foregroundStyle(Theme.mutedInk)
            Text("No corrections yet")
                .font(.headline)
            Text("Use the SoundsRight keyboard while you text. Every correction gets saved here, so you can see what you get wrong most.")
                .font(.subheadline)
                .foregroundStyle(Theme.mutedInk)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    /// Your most common mistake, shown big as a real correction. Tapping it
    /// opens its page; "Practice this" starts a short session.
    private func topMistake(_ pattern: JournalStore.Pattern) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            NavigationLink {
                PatternDetailView(store: store, point: pattern.point)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(pattern.count > 1 ? "You keep doing this one · \(pattern.count) times" : "Watch for this one")
                        .font(.footnote)
                        .foregroundStyle(Theme.mutedInk)
                    if let item = pattern.newestItem {
                        TrackedChanges(original: item.from, corrected: item.to)
                            .font(.largeTitle)
                    }
                    Text(pattern.point.capitalizedFirst)
                        .font(.body)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())     // the empty space is tappable too
            }
            .buttonStyle(.plain)

            Button("Practice this") {
                practice = RedoSession(items: store.redoSet(for: pattern.point))
            }
            .buttonStyle(InkButtonStyle())
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Recent")
            ForEach(store.latest) { entry in
                NavigationLink {
                    EntryDetailView(store: store, entry: entry)
                } label: {
                    EntryRow(entry: entry)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink {
                AllMistakesView(store: store)
            } label: {
                LinkRow(title: "All mistakes")
            }
            if !store.wordsLookedUp.isEmpty {
                NavigationLink {
                    WordsView(store: store)
                } label: {
                    LinkRow(title: "Words you looked up")
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The two list pages

/// Every kind of mistake, most common first, then every correction.
struct AllMistakesView: View {
    @ObservedObject var store: JournalStore

    var body: some View {
        let patterns = store.allPatterns
        ScrollView {
            // Lazy: rows are only built as you scroll to them, so a long journal stays fast.
            LazyVStack(alignment: .leading, spacing: 0) {
                if !patterns.isEmpty {
                    SectionTitle("Most common")
                    ForEach(patterns) { pattern in
                        NavigationLink {
                            PatternDetailView(store: store, point: pattern.point)
                        } label: {
                            PatternRow(pattern: pattern)
                        }
                    }
                }
                SectionTitle("Every correction")
                    .padding(.top, patterns.isEmpty ? 0 : 28)
                ForEach(store.entries) { entry in
                    NavigationLink {
                        EntryDetailView(store: store, entry: entry)
                    } label: {
                        EntryRow(entry: entry)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(20)
        }
        .pageStyle()
        .navigationTitle("All mistakes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// English words you had to fill in, most looked-up first.
struct WordsView: View {
    @ObservedObject var store: JournalStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.wordsLookedUp) { word in
                    NavigationLink {
                        WordDetailView(store: store, point: word.point)
                    } label: {
                        WordRow(point: word.point, count: word.count)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(20)
        }
        .pageStyle()
        .navigationTitle("Words you looked up")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Rows

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.headline)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One line of the journal: a thin line on top.
struct RuledRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
        }
        .contentShape(Rectangle())     // the whole row is tappable
    }
}

/// "All mistakes ›"
struct LinkRow: View {
    let title: String

    var body: some View {
        RuledRow {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.mutedInk)
            }
            .padding(.vertical, 2)
        }
    }
}

/// A mistake you make, shown as its newest real correction.
struct PatternRow: View {
    let pattern: JournalStore.Pattern

    var body: some View {
        RuledRow {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    if let item = pattern.newestItem {
                        TrackedChanges(original: item.from, corrected: item.to)
                            .font(.title3)
                    }
                    Text(pattern.point.capitalizedFirst)
                        .font(.footnote)
                        .foregroundStyle(Theme.mutedInk)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("\(pattern.count)×")
                    .font(.footnote)
                    .foregroundStyle(Theme.mutedInk)
            }
        }
    }
}

struct WordRow: View {
    let point: String     // e.g. "订 = book / reserve"
    let count: Int

    var body: some View {
        // Split "订 = book / reserve" into the Chinese word and its meaning.
        let parts = point.components(separatedBy: " = ")
        let chinese = parts.first ?? point
        let english = parts.count > 1 ? parts.dropFirst().joined(separator: " = ") : ""
        RuledRow {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(chinese).font(.title3)
                if containsChinese(chinese) {
                    Text(pinyin(chinese)).font(.footnote).foregroundStyle(Theme.mutedInk)
                }
                Spacer(minLength: 0)
                Text(count > 1 ? "\(english) ×\(count)" : english)
                    .font(.subheadline)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

struct EntryRow: View {
    let entry: JournalEntry

    var body: some View {
        RuledRow {
            VStack(alignment: .leading, spacing: 4) {
                TrackedChanges(original: entry.original, corrected: entry.corrected)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                Text(entry.metaLine)
                    .font(.footnote)
                    .foregroundStyle(Theme.mutedInk)
            }
        }
    }
}

extension JournalEntry.Item {
    /// Sometimes the reason and the point are the same words ("Time words go
    /// before the verb."), so the page should only say it once.
    var reasonRepeatsPoint: Bool {
        guard let point else { return false }
        return reason.trimmingCharacters(in: .punctuationCharacters).lowercased() == point.lowercased()
    }
}

extension JournalEntry {
    /// "Today · making plans · polite"
    var metaLine: String {
        var parts = [Self.dayText(date)]
        if let topic, topic != "other" { parts.append(topic) }
        if tone != "casual" { parts.append(tone) }
        return parts.joined(separator: " · ")
    }

    static func dayText(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

// MARK: - Detail screens

/// One mistake's page: the correction, why, and every time you made it.
struct PatternDetailView: View {
    @ObservedObject var store: JournalStore
    let point: String
    @State private var practice: RedoSession?

    var body: some View {
        let examples = store.examples(of: point)      // newest first
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    if let item = examples.first?.items.first(where: { $0.point == point }) {
                        TrackedChanges(original: item.from, corrected: item.to)
                            .font(.system(.largeTitle, weight: .medium))
                        Text(point.capitalizedFirst).font(Theme.heading(.title3))
                        if !item.reasonRepeatsPoint {
                            Text(item.reason).foregroundStyle(Theme.mutedInk)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 0) {
                    SectionTitle(examples.count == 1 ? "When it happened" : "Your \(examples.count) times")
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        // Stays at the bottom of the screen while the list scrolls.
        .safeAreaInset(edge: .bottom) {
            if !examples.isEmpty {
                Button("Practice this") {
                    practice = RedoSession(items: store.redoSet(for: point))
                }
                .buttonStyle(InkButtonStyle())
                .padding(20)
                .background(Theme.page)
            }
        }
        .pageStyle()
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $practice) { RedoSessionView(items: $0.items) }
    }
}

/// One correction in full: red/green line, each change with pinyin and reason.
struct EntryDetailView: View {
    @ObservedObject var store: JournalStore
    let entry: JournalEntry
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.metaLine).font(.caption).foregroundStyle(Theme.mutedInk)
                    TrackedChanges(original: entry.original, corrected: entry.corrected)
                        .font(.title2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 18)

                ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                    RuledRow {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 8) {
                                ChineseWithPinyin(text: item.from, color: Theme.wrong)
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.mutedInk).padding(.top, 6)
                                ChineseWithPinyin(text: item.to, color: Theme.right)
                            }
                            Text(item.reason)
                                .font(.subheadline)
                                .foregroundStyle(Theme.mutedInk)
                            if let point = item.point, !item.reasonRepeatsPoint {
                                Text(point.capitalizedFirst)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Theme.ink)
                            }
                        }
                    }
                }

                Button("Delete from journal", role: .destructive) { confirmDelete = true }
                    .foregroundStyle(.red)      // the page's ink tint would hide the warning color
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .padding(20)
        }
        .pageStyle()
        .navigationTitle(JournalEntry.dayText(entry.date))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this correction from your journal?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(entry)
                dismiss()
            }
        }
    }
}

struct ChineseWithPinyin: View {
    let text: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(text.isEmpty ? "—" : text)
                .font(.title3.weight(.medium))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            if containsChinese(text) {
                Text(pinyin(text)).font(.caption2).foregroundStyle(Theme.mutedInk)
            }
        }
    }
}

// MARK: - A simple wrapping row (for the word chips)

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width == .infinity ? x : width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

extension String {
    /// "time words go before the verb" → "Time words go before the verb"
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
