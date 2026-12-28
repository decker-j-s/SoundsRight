import SwiftUI
import UIKit

// First-launch setup: five short screens that take someone from opening the
// app to their first check. Shown once (see RootView in AccuracyKeyboardApp).
//
//   1. Welcome        what it does, with a real example
//   2. Add keyboard   Settings › Keyboards (turns green once it's added)
//   3. Full Access    why it's needed, in plain words, before Apple's warning
//   4. How to use     the three taps, plus a box to try it right away
//   5. Sharing        the "help improve it" switch: off unless they turn it on
struct OnboardingView: View {
    /// Called when they tap Done on the last screen.
    let onFinish: () -> Void

    // Which screen they're on. Saved on the phone (@AppStorage, not @State)
    // because iOS restarts the app when Full Access is switched on, and setup
    // should pick up where it was instead of starting over.
    @AppStorage("setupPage") private var page = 0
    @State private var keyboardAdded = KeyboardStatus.isAdded
    @State private var fullAccess = KeyboardStatus.hasFullAccess
    @State private var share = KeyboardStatus.savedSharing   // off for new people; "Show setup again" keeps their choice
    @State private var tryText = "我昨天不去学校"
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            dots
                .padding(.top, 12)

            // Each page fills the screen; the button stays at the bottom.
            Group {
                switch page {
                case 0: welcome
                case 1: addKeyboard
                case 2: allowFullAccess
                case 3: howToUse
                default: sharing
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 24)
            .padding(.top, 28)
        }
        .pageStyle()
        // Coming back from Settings: look again whether the keyboard and Full
        // Access are on, so the checkmarks turn green by themselves.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                keyboardAdded = KeyboardStatus.isAdded
                fullAccess = KeyboardStatus.hasFullAccess
            }
        }
    }

    // MARK: - The five screens

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 16) {
            // A real correction, the way the keyboard shows it.
            VStack(spacing: 10) {
                TrackedChanges(original: "我昨天不去学校", corrected: "我昨天没去学校")
                    .font(.title)
                Text("Use 没 for things that didn't happen in the past.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedInk)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .softCard()
            .padding(.bottom, 12)

            Text("Text in Chinese without second-guessing")
                .font(Theme.heading(.title))
            Text("Before you send, check your message. You'll see what a native speaker would change, with pinyin and a short reason.")
                .foregroundStyle(Theme.mutedInk)

            Spacer()
            mainButton("Get started") { next() }
        }
    }

    private var addKeyboard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add SoundsRight").font(Theme.heading(.title))
            Text("It works next to your usual Chinese keyboard.")
                .foregroundStyle(Theme.mutedInk)

            card {
                step(1, "Tap **Open Settings**")
                step(2, "Tap **Keyboards**")
                step(3, "Turn on **SoundsRight**")
            }

            status(keyboardAdded, done: "Keyboard added", waiting: "This turns green once it's added")

            Spacer()
            if keyboardAdded {
                mainButton("Next") { next() }
            } else {
                mainButton("Open Settings") { openSettings() }
                skipButton("I've done this") { next() }
            }
        }
    }

    private var allowFullAccess: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Turn on Allow Full Access").font(Theme.heading(.title))
            Text("The keyboard needs the internet to check your message. iPhone calls that \"Full Access\" and shows a scary warning. Here's what it really means:")
                .foregroundStyle(Theme.mutedInk)

            card {
                check("Only sends a message when you tap Check")
                check("Never sees passwords or what you type elsewhere")
                check("No names, no contacts")
            }

            card {
                step(1, "Tap **Open Settings**, then **Keyboards**")
                step(2, "Turn on **Allow Full Access**")
            }

            // The keyboard can only tell the app about Full Access once it has
            // been opened, so this may stay grey until they try it on the next screen.
            if fullAccess {
                status(true, done: "Full Access is on", waiting: "")
            }

            Spacer()
            mainButton("Open Settings") { openSettings() }
            skipButton("I've done this") { next() }
        }
    }

    private var howToUse: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Scrolls when the keyboard leaves too little room, so the try-it
            // box never gets squished.
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Three taps").font(Theme.heading(.title))

                        card {
                            step(1, "Type in your Chinese keyboard as usual")
                            step(2, "Tap \(Image(systemName: "globe")) to switch to SoundsRight")
                            step(3, "Tap **Check**")
                        }

                        Text("Try it here")
                            .font(.subheadline)
                            .foregroundStyle(Theme.mutedInk)
                        TextField("Type a message", text: $tryText, axis: .vertical)
                            .font(.title3)
                            .modifier(WritingLine(active: true))
                            .id("tryBox")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)     // only scrolls if it has to
                // The keyboard gets taller when a result comes in: keep the box in view.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                    withAnimation { scroll.scrollTo("tryBox", anchor: .bottom) }
                }
            }

            mainButton("Next") { next() }
        }
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Help make the keyboard better").font(Theme.heading(.title))
            Text("If you turn this on, messages you check are saved, so we can see where the keyboard is wrong and fix it.")
                .foregroundStyle(Theme.mutedInk)

            Toggle("Share checked messages", isOn: $share)
                .tint(Theme.right)
                .softCard()

            Text("Only messages you tap Check on. Never your name or contacts. Used to test and train our own correction model. Turn it off or delete your data anytime in Settings.")
                .font(.footnote)
                .foregroundStyle(Theme.mutedInk)

            Spacer()
            // Done works the same whether the switch is on or off.
            mainButton("Done") {
                KeyboardStatus.setSharing(share)
                page = 0   // so "Show setup again" starts from the first screen
                onFinish()
            }
        }
    }

    // MARK: - Small pieces

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<5) { i in
                Circle()
                    .fill(i <= page ? Theme.ink : Theme.line)
                    .frame(width: 7, height: 7)
            }
        }
    }

    private func next() {
        withAnimation(.easeInOut(duration: 0.2)) { page += 1 }
    }

    private func openSettings() {
        // Opens this app's page in Settings, which has the Keyboards row.
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .softCard()
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number).").foregroundStyle(Theme.mutedInk)
                .frame(width: 20, alignment: .leading)   // so the steps line up
            Text(text)
                .fixedSize(horizontal: false, vertical: true)   // wrap, never "as us…"
        }
    }

    private func check(_ text: String) -> some View {
        Label(text, systemImage: "checkmark")
            .font(.subheadline)
    }

    private func status(_ ok: Bool, done: String, waiting: String) -> some View {
        Label(ok ? done : waiting, systemImage: ok ? "checkmark.circle.fill" : "circle")
            .font(.subheadline)
            .foregroundStyle(ok ? Theme.right : Theme.mutedInk)
    }

    private func mainButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(InkButtonStyle())
            .padding(.bottom, 8)
    }

    private func skipButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
    }
}

/// What the app can find out about the keyboard, and the sharing setting.
/// Settings shared with the keyboard live in the App Group.
enum KeyboardStatus {
    private static let shared = UserDefaults(suiteName: "group.com.jacobdecker.AccuracyKeyboard")
    private static let keyboardID = "com.jacobdecker.AccuracyKeyboard.Keyboard"

    /// Whether AccuracyKeyboard is in the iPhone's list of keyboards.
    static var isAdded: Bool {
        let keyboards = UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String] ?? []
        return keyboards.contains(keyboardID)
    }

    /// The keyboard writes this the first time it opens with Full Access on
    /// (KeyboardViewController.viewDidLoad). Apps can't check Full Access directly.
    static var hasFullAccess: Bool {
        shared?.bool(forKey: "keyboardFullAccess") ?? false
    }

    /// What they chose before, or off if they've never chosen. (Not
    /// ClaudeClient.shareChecks: that's on by default in Xcode builds.)
    static var savedSharing: Bool {
        shared?.bool(forKey: "shareChecks") ?? false
    }

    /// The onboarding switch. ClaudeClient.shareChecks reads the same key.
    static func setSharing(_ on: Bool) {
        shared?.set(on, forKey: "shareChecks")
    }
}
