import SwiftUI

// Settings (the gear on the Journal): whether the keyboard is set up, the
// sharing switch from onboarding, Delete my data, and the privacy policy.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("onboarded") private var onboarded = true

    @State private var keyboardAdded = KeyboardStatus.isAdded
    @State private var fullAccess = KeyboardStatus.hasFullAccess
    @State private var share = ClaudeClient.shareChecks
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var deleteMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Keyboard") {
                    status("Keyboard added", keyboardAdded)
                    status("Full Access", fullAccess)
                    Button("Show setup again") { onboarded = false }
                }

                Section {
                    Toggle("Share checked messages", isOn: $share)
                        .onChange(of: share) { _, on in KeyboardStatus.setSharing(on) }
                    Button("Delete my data", role: .destructive) { confirmDelete = true }
                        .disabled(deleting)
                    Link("Privacy policy", destination: URL(string: Secrets.serverURL + "/privacy")!)
                } header: {
                    Text("Privacy")
                } footer: {
                    Text(deleteMessage ?? "Only messages you tap Check on. Used to test and train our own correction model.")
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Delete your shared messages?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { Task { await deleteData() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Everything this phone shared is removed from our server. This can't be undone. Your journal on this phone stays.")
            }
            // Back from the Settings app: look again.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    keyboardAdded = KeyboardStatus.isAdded
                    fullAccess = KeyboardStatus.hasFullAccess
                }
            }
        }
    }

    private func status(_ title: String, _ ok: Bool) -> some View {
        LabeledContent(title) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ok ? .green : .secondary)
        }
    }

    private func deleteData() async {
        deleting = true
        defer { deleting = false }
        do {
            try await ClaudeClient.deleteSharedData()
            deleteMessage = "Deleted. Everything this phone shared was removed."
        } catch {
            deleteMessage = "Couldn't delete right now: \(error.localizedDescription) Try again in a moment."
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
