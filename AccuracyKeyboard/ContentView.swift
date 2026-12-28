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

            PracticeView(store: store)
                .tabItem { Label("Practice", systemImage: "pencil") }
        }
        .tint(Theme.ink)         // the selected tab
        // Reload every time the app comes to the front: the keyboard saves
        // new corrections while the app is closed.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.reload() }
        }
    }
}

#Preview {
    ContentView()
}
