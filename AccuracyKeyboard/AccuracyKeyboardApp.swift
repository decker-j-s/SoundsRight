//
//  AccuracyKeyboardApp.swift
//  AccuracyKeyboard
//
//  Created by Jacob Decker on 11/24/26.
//

import SwiftUI

@main
struct AccuracyKeyboardApp: App {
    var body: some Scene {
        WindowGroup {
            LaunchContainer()
        }
    }
}

/// Opening animation (only when the app starts from closed). It starts on the
/// same plain background as the launch screen, then acts out what the app does: 不 gets
/// crossed out in red pen, 没 bounces in green, and it fades into the app.
struct LaunchContainer: View {
    @State private var step = 0       // 0 = start, 1 = 不 in, 2 = crossed out, 3 = 没 in, 4 = leaving
    @State private var showSplash = true

    var body: some View {
        ZStack {
            RootView()

            if showSplash {
                Theme.page
                    .ignoresSafeArea()
                    .opacity(step >= 4 ? 0 : 1)

                VStack(spacing: 4) {
                    Text("不")
                        .foregroundStyle(Theme.ink)
                        .opacity(step >= 1 ? (step >= 3 ? 0.55 : 1) : 0)
                        .scaleEffect(step >= 1 ? 1 : 0.8)
                        // The red line grows from left to right across 不.
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Theme.wrong)
                                .frame(width: step >= 2 ? 130 : 0, height: 12)
                                .rotationEffect(.degrees(-5))     // tilted like a pen stroke
                                .offset(x: -5, y: 2)
                        }
                    Text("没")
                        .foregroundStyle(Theme.right)
                        .opacity(step >= 3 ? 1 : 0)
                        .scaleEffect(step >= 3 ? 1 : 0.4)
                        .offset(y: step >= 3 ? 0 : 30)
                }
                .font(.system(size: 120, weight: .semibold))
                // Leaving: the characters grow and fade as the background fades away.
                .scaleEffect(step >= 4 ? 1.6 : 1)
                .opacity(step >= 4 ? 0 : 1)
            }
        }
        .task {
            withAnimation(.spring(duration: 0.3)) { step = 1 }
            try? await Task.sleep(for: .seconds(0.25))
            withAnimation(.easeOut(duration: 0.25)) { step = 2 }
            try? await Task.sleep(for: .seconds(0.25))
            withAnimation(.spring(duration: 0.4, bounce: 0.45)) { step = 3 }
            try? await Task.sleep(for: .seconds(0.5))
            withAnimation(.easeIn(duration: 0.35)) { step = 4 }
            try? await Task.sleep(for: .seconds(0.35))
            showSplash = false
        }
    }
}

/// The first time the app opens: setup (OnboardingView). After that: the app.
struct RootView: View {
    @AppStorage("onboarded") private var onboarded = false

    var body: some View {
        if onboarded {
            ContentView()
        } else {
            OnboardingView { withAnimation { onboarded = true } }
        }
    }
}
