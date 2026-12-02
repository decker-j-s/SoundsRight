//
//  ContentView.swift
//  AccuracyKeyboard
//
//  Created by Jacob Decker on 11/24/26.
//

import SwiftUI

// The iPhone app: two tabs. The keyboard does the checking while you text;
// this app is where you review your mistakes (and, next, practice them).
struct ContentView: View {
    @StateObject private var store = JournalStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            JournalView(store: store)
                .tabItem { Label("Journal", systemImage: "book") }

            PracticePlaceholderView()
                .tabItem { Label("Practice", systemImage: "sparkles") }
        }
        // Reload every time the app comes to the front: the keyboard saves
        // new corrections while the app is closed.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.reload() }
        }
    }
}

struct PracticePlaceholderView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("Practice is coming soon")
                    .font(.headline)
                Text("Texting role-plays and quick drills built from the mistakes in your journal.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Practice")
        }
    }
}

#Preview {
    ContentView()
}
