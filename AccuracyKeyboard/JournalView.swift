import SwiftUI

// The Journal tab: your most common mistakes first (patterns), then the
// English words you had to look up, then your recent corrections.
struct JournalView: View {
    @ObservedObject var store: JournalStore
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if store.entries.isEmpty {
                        emptyState
                    } else {
                        patternsSection
                        wordsSection
                        recentSection
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Journal")
            .sheet(isPresented: $showSettings) { SettingsView() }
            .toolbar {
                // Settings: keyboard status, the sharing switch, Delete my data.
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !store.entries.isEmpty {
                        // A small menu with two ways to export. Each opens the
                        // share sheet (Copy, AirDrop, Notes…).
                        Menu {
                            // Every saved message as plain text, one per line.
                            ShareLink(item: exportText) {
                                Label("Share my texts", systemImage: "text.bubble")
                            }
                            // The journal file itself (fixes, reasons, labels), for
                            // the dataset on the Mac: AirDrop it, then data.py import.
                            ShareLink(item: Journal.fileURL) {
                                Label("Export full data", systemImage: "doc.badge.arrow.up")
                            }
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }

    /// Your original messages, oldest first, one per line, no repeats.
    /// Line breaks inside a message become spaces so each message stays on one line.
    private var exportText: String {
        var seen = Set<String>()
        var lines: [String] = []
        for entry in store.entries.reversed() {
            let line = entry.original
                .components(separatedBy: .newlines)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            if !line.isEmpty && seen.insert(line).inserted {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Sections

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "book.closed")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("No corrections yet")
                .font(.headline)
            Text("Use the SoundsRight keyboard while you text. Every correction gets saved here, so you can see what you get wrong most.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    @ViewBuilder
    private var patternsSection: some View {
        let patterns = store.patterns
        if !patterns.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("What you get wrong most", subtitle: "Last 30 days")
                let maxCount = patterns.first?.count ?? 1
                ForEach(patterns.prefix(8)) { pattern in
                    NavigationLink {
                        PatternDetailView(store: store, point: pattern.point)
                    } label: {
                        PatternRow(pattern: pattern, maxCount: maxCount)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var wordsSection: some View {
        let words = store.wordsLookedUp
        if !words.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Words you looked up", subtitle: "English you filled in")
                FlowLayout(spacing: 8) {
                    ForEach(words) { word in
                        NavigationLink {
                            WordDetailView(store: store, point: word.point)
                        } label: {
                            WordChip(point: word.point, count: word.count)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Recent", subtitle: nil)
            ForEach(store.entries.prefix(15)) { entry in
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

// MARK: - Rows

struct SectionTitle: View {
    let title: String
    let subtitle: String?
    init(_ title: String, subtitle: String?) { self.title = title; self.subtitle = subtitle }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.title3.weight(.semibold))
            if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

struct PatternRow: View {
    let pattern: JournalStore.Pattern
    let maxCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(pattern.point.capitalizedFirst)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                Spacer()
                Text("\(pattern.count)")
                    .font(.title3.weight(.semibold))
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            // Bar: how common this is compared to your most common mistake.
            GeometryReader { geo in
                Capsule().fill(.blue.opacity(0.15))
                    .overlay(alignment: .leading) {
                        Capsule().fill(.blue)
                            .frame(width: geo.size.width * CGFloat(pattern.count) / CGFloat(max(maxCount, 1)))
                    }
            }
            .frame(height: 6)
            if let topic = pattern.mainTopic {
                Text("Mostly about \(topic)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct WordChip: View {
    let point: String     // e.g. "订 = book / reserve"
    let count: Int

    var body: some View {
        // Split "订 = book / reserve" into the Chinese word and its meaning.
        let parts = point.components(separatedBy: " = ")
        let chinese = parts.first ?? point
        let english = parts.count > 1 ? parts.dropFirst().joined(separator: " = ") : ""
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(chinese).font(.headline)
                if count > 1 { Text("×\(count)").font(.caption2).foregroundStyle(.secondary) }
            }
            if containsChinese(chinese) {
                Text(pinyin(chinese)).font(.caption2).foregroundStyle(.secondary)
            }
            if !english.isEmpty {
                Text(english).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct EntryRow: View {
    let entry: JournalEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TrackedChanges(original: entry.original, corrected: entry.corrected)
                .font(.body)
            Text(entry.metaLine)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// The red/green line, same style as the keyboard.
struct TrackedChanges: View {
    let original: String
    let corrected: String

    var body: some View {
        var line = AttributedString()
        for segment in diffSegments(original: original, corrected: corrected) {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .same: break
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

/// Every correction for one language point.
struct PatternDetailView: View {
    @ObservedObject var store: JournalStore
    let point: String

    var body: some View {
        let examples = store.examples(of: point)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(examples.count == 1 ? "1 time" : "\(examples.count) times")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ForEach(examples) { entry in
                    NavigationLink {
                        EntryDetailView(store: store, entry: entry)
                    } label: {
                        EntryRow(entry: entry)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(point.capitalizedFirst)
        .navigationBarTitleDisplayMode(.inline)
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
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.metaLine).font(.caption).foregroundStyle(.secondary)
                    TrackedChanges(original: entry.original, corrected: entry.corrected)
                        .font(.title3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 8) {
                            ChineseWithPinyin(text: item.from, color: .red)
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary).padding(.top, 6)
                            ChineseWithPinyin(text: item.to, color: .green)
                        }
                        Text(item.reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let point = item.point {
                            Text(point.capitalizedFirst)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.blue)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                }

                Button("Delete from journal", role: .destructive) { confirmDelete = true }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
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
                Text(pinyin(text)).font(.caption2).foregroundStyle(.secondary)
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
