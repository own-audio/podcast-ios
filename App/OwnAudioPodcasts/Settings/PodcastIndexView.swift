import PodcastLibrary
import SwiftUI

/// The listener's own Podcast Index key: kept in the Keychain, checked with one search before
/// it is kept, and sent nowhere but the Podcast Index.
struct PodcastIndexView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var secret = ""
    @State private var isChecking = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("API Key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("podcastIndex.key")
                SecureField("API Secret", text: $secret)
                    .accessibilityIdentifier("podcastIndex.secret")
            } footer: {
                Text("What you search for in Discover then goes to the Podcast Index too. The key stays on this device.")
            }
            Section {
                Link("Get a Free Key", destination: URL(string: "https://api.podcastindex.org/signup")!)
            }
            if let error {
                Section { Text(error).foregroundStyle(Theme.Colors.error).accessibilityIdentifier("podcastIndex.error") }
            }
            if model.podcastIndexKey != nil {
                Section {
                    Button("Remove Key", role: .destructive) {
                        Task {
                            try? await model.setPodcastIndexKey(nil)
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("podcastIndex.remove")
                }
            }
        }
        .navigationTitle("Podcast Index")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await save() }
                } label: {
                    if isChecking { ProgressView() } else { Text("Save") }
                }
                .disabled(trimmed(key).isEmpty || trimmed(secret).isEmpty || isChecking)
                .accessibilityIdentifier("podcastIndex.save")
            }
        }
        .onAppear {
            key = model.podcastIndexKey?.key ?? ""
            secret = model.podcastIndexKey?.secret ?? ""
        }
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() async {
        isChecking = true
        defer { isChecking = false }
        error = nil
        do {
            try await model.setPodcastIndexKey(PodcastIndexKey(key: trimmed(key), secret: trimmed(secret)))
            dismiss()
        } catch SourceError.signInRejected {
            error = String(localized: "The Podcast Index didn't accept this key and secret.")
        } catch {
            self.error = String(localized: "The Podcast Index can't be reached right now.")
        }
    }
}
