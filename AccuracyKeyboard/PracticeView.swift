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
                VStack(alignment: .leading, spacing: 12) {
                    Text("Picked from your journal")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    redoCard
                    drillCard
                    comingSoonCard(icon: "message", title: "Text someone in Chinese",
                                   detail: "Role-play texting about the topics you find hardest")
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Practice")
            .fullScreenCover(item: $redo) { session in
                RedoSessionView(items: session.items)
            }
            .fullScreenCover(item: $drill) { session in
                DrillSessionView(points: session.points)
            }
        }
    }

    // MARK: - Cards

    @ViewBuilder
    private var redoCard: some View {
        let candidates = store.redoSet()
        let topPoints = Array(Set(candidates.flatMap { $0.items.compactMap(\.point) })).prefix(2)

        Button {
            redo = RedoSession(items: candidates)
        } label: {
            PracticeCard(icon: "arrow.counterclockwise",
                         title: "Redo your mistakes",
                         detail: candidates.isEmpty
                            ? "Use the keyboard while you text. Your mistakes show up here to practice."
                            : "\(candidates.count) from your journal · about 2 min",
                         tags: topPoints.map(\.capitalizedFirst),
                         enabled: !candidates.isEmpty)
        }
        .buttonStyle(.plain)
        .disabled(candidates.isEmpty)
    }

    // "Say it naturally": new English situations built on your weak points.
    @ViewBuilder
    private var drillCard: some View {
        let points = store.drillPoints()
        Button {
            drill = DrillSession(points: points)
        } label: {
            PracticeCard(icon: "bolt",
                         title: "Say it naturally",
                         detail: points.isEmpty
                            ? "Use the keyboard while you text. Drills get built from your mistakes."
                            : "Text \(points.count) new situations in Chinese · about 3 min",
                         tags: points.prefix(2).map { $0.point.capitalizedFirst },
                         enabled: !points.isEmpty)
        }
        .buttonStyle(.plain)
        .disabled(points.isEmpty)
    }

    private func comingSoonCard(icon: String, title: String, detail: String) -> some View {
        PracticeCard(icon: icon, title: title, detail: detail, tags: ["Coming soon"], enabled: false)
    }
}

struct RedoSession: Identifiable {
    let id = UUID()
    let items: [JournalEntry]
}

struct PracticeCard: View {
    let icon: String
    let title: String
    let detail: String
    let tags: [String]
    let enabled: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(enabled ? .blue : .secondary)
                .frame(width: 40, height: 40)
                .background((enabled ? Color.blue : Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !tags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((enabled ? Color.blue : Color.secondary).opacity(0.12), in: Capsule())
                                .foregroundStyle(enabled ? .blue : .secondary)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            if enabled {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).padding(.top, 12)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .opacity(enabled ? 1 : 0.6)
    }
}
