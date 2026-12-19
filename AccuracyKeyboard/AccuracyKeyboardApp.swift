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
/// same blue as the icon and the launch screen, then acts out what the app does:
/// 不 gets crossed out in red, 没 bounces in green, and the blue opens up into the app.
struct LaunchContainer: View {
    @State private var step = 0       // 0 = start, 1 = 不 in, 2 = crossed out, 3 = 没 in, 4 = leaving
    @State private var showSplash = true

    private let blue = Color("LaunchBlue")
    private let pink = Color(red: 0xF7/255, green: 0xC1/255, blue: 0xC1/255)
    private let red = Color(red: 0xE2/255, green: 0x4B/255, blue: 0x4A/255)
    private let green = Color(red: 0xC0/255, green: 0xDD/255, blue: 0x97/255)

    var body: some View {
        ZStack {
            RootView()

            if showSplash {
                blue
                    .ignoresSafeArea()
                    .opacity(step >= 4 ? 0 : 1)

                VStack(spacing: 4) {
                    Text("不")
                        .foregroundStyle(pink)
                        .opacity(step >= 1 ? (step >= 3 ? 0.55 : 1) : 0)
                        .scaleEffect(step >= 1 ? 1 : 0.8)
                        // The red line grows from left to right across 不.
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(red)
                                .frame(width: step >= 2 ? 130 : 0, height: 12)
                                .offset(x: -5, y: 2)
                        }
                    Text("没")
                        .foregroundStyle(green)
                        .opacity(step >= 3 ? 1 : 0)
                        .scaleEffect(step >= 3 ? 1 : 0.4)
                        .offset(y: step >= 3 ? 0 : 30)
                }
                .font(.system(size: 120, weight: .semibold))
                // Leaving: the characters grow and fade as the blue fades away.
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
