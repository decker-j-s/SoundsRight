import SwiftUI

// The Practice tab: exercises picked from your journal.
// Live now: "Redo your mistakes" and "Say it naturally". Role-play comes later.
struct PracticeView: View {
    @ObservedObject var store: JournalStore
    // The mistakes for the session that's open (nil = closed). Passing the list
    // itself into the cover means it can't open before the list is ready.
    @State private var redo: RedoSession?
    @State private var drill: DrillSession?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Practice")
                            .font(Theme.heading(.largeTitle))
                            .accessibilityAddTraits(.isHeader)
                        Text("Picked from your journal")
                            .font(.footnote)
                            .foregroundStyle(Theme.mutedInk)
                    }
                    .padding(.bottom, 28)

                    redoRow
                    drillRow
                    PracticeRow(title: "Text someone in Chinese", detail: "Coming soon", enabled: false)
                }
                .padding(20)
            }
            .pageStyle()
            .navigationTitle("Practice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Hides the small system title: the page has its own, like the Journal.
                ToolbarItem(placement: .principal) { Text("").accessibilityHidden(true) }
            }
            .fullScreenCover(item: $redo) { session in
                RedoSessionView(items: session.items)
            }
            .fullScreenCover(item: $drill) { session in
                DrillSessionView(points: session.points)
            }
        }
    }

    // MARK: - Exercises

    @ViewBuilder
    private var redoRow: some View {
        let candidates = store.redoSet()
        Button {
            redo = RedoSession(items: candidates)
        } label: {
            PracticeRow(title: "Redo your mistakes",
                        detail: candidates.isEmpty
                            ? "Use the keyboard while you text. Your mistakes show up here to practice."
                            : "\(candidates.count) from your journal · about 2 min",
                        enabled: !candidates.isEmpty)
        }
        .buttonStyle(.plain)
        .disabled(candidates.isEmpty)
    }

    // "Say it naturally": new English situations built on your weak points.
    @ViewBuilder
    private var drillRow: some View {
        let points = store.drillPoints()
        Button {
            drill = DrillSession(points: points)
        } label: {
            PracticeRow(title: "Say it naturally",
                        detail: points.isEmpty
                            ? "Use the keyboard while you text. Drills get built from your mistakes."
                            : "Text \(points.count) new situations in Chinese · about 3 min",
                        enabled: !points.isEmpty)
        }
        .buttonStyle(.plain)
        .disabled(points.isEmpty)
    }
}

struct RedoSession: Identifiable {
    let id = UUID()
    let items: [JournalEntry]
}

/// One exercise in the list.
struct PracticeRow: View {
    let title: String
    let detail: String
    let enabled: Bool

    var body: some View {
        RuledRow {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Theme.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if enabled {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.mutedInk)
                }
            }
            .padding(.vertical, 6)
        }
        .opacity(enabled ? 1 : 0.6)
    }
}
