import OwnAudioKit
import PodcastLibrary
import SwiftUI

/// The episode's translations, made by an own.audio server from the transcript the show
/// publishes and read in a synthetic voice: each finished one plays here, one being made shows
/// how far it is, and another language can be ordered at a quoted price. Shown only where the
/// server translates and the episode has a transcript, as the summaries are.
struct EpisodeTranslationsSection: View {
    @Environment(AppModel.self) private var model
    let item: SourcedEpisode
    @State private var available = false
    @State private var translations: [EpisodeTranslation] = []
    @State private var isOrdering = false
    @State private var message: String?

    /// How often a translation being made is asked about while the screen is open.
    static let pollInterval: Duration = .seconds(8)

    var body: some View {
        Group {
            if available {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("Translations").font(.headline)
                    ForEach(translations) { translation in
                        row(translation)
                    }
                    if let notice = translations.first(where: \.isPlayable)?.notice, !notice.isEmpty {
                        Label {
                            Text(notice)
                        } icon: {
                            Image(systemName: "character.bubble")
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.Colors.muted)
                        .accessibilityIdentifier("episode.translationNotice")
                    }
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(Theme.Colors.muted).accessibilityIdentifier("episode.translationMessage")
                    }
                    Button {
                        isOrdering = true
                    } label: {
                        Label(translations.isEmpty ? "Translate this episode" : "Translate to another language", systemImage: "translate")
                            .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("episode.translate")
                }
                .sheet(isPresented: $isOrdering) {
                    TranslateEpisodeSheet(item: item) { made, alreadyMade in
                        message = alreadyMade
                            ? String(localized: "This translation is already made") + ". " + String(localized: "It's under the episode. Nothing new was charged.")
                            : String(localized: "Translation started") + ". " + String(localized: "It appears under the episode when it's ready.")
                        if let index = translations.firstIndex(where: { $0.id == made.id }) {
                            translations[index] = made
                        } else {
                            translations.insert(made, at: 0)
                        }
                    }
                }
            }
        }
        .task(id: item.id) {
            available = await model.offersTranslation(item)
            guard available else { return }
            await reload()
        }
        // Asks again while one is being made, and stops when the screen goes away.
        .task(id: inProgressIds) {
            guard available, !inProgressIds.isEmpty else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled else { return }
                await reload()
                if inProgressIds.isEmpty { return }
            }
        }
    }

    private var inProgressIds: [String] {
        translations.filter(\.status.isInProgress).map(\.id)
    }

    private func reload() async {
        guard let fresh = try? await model.translations(item) else { return }
        translations = fresh
    }

    @ViewBuilder private func row(_ translation: EpisodeTranslation) -> some View {
        let language = AppModel.languageName(translation.targetLanguage)
        switch translation.status {
        case .complete:
            let playable = AppModel.translationItem(translation, of: item)
            let isCurrent = playable.map { model.nowPlaying?.id == $0.id } ?? false
            let isPlaying = isCurrent && model.engine.isPlaying
            Button {
                if isCurrent {
                    if isPlaying { model.engine.pause() } else { model.engine.play() }
                } else {
                    Task { await model.play(translation, of: item) }
                }
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 20)
                    Text(language).foregroundStyle(Theme.Colors.foreground)
                    Text(detail(translation, playable: playable)).foregroundStyle(Theme.Colors.muted)
                    Spacer()
                }
                .font(.subheadline)
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
            }
            .disabled(playable.map { !model.canPlay($0) } ?? true)
            .accessibilityLabel(isPlaying ? String(localized: "Pause") : String(localized: "Play the \(language) translation"))
            .accessibilityValue(detail(translation, playable: playable))
            .accessibilityIdentifier("episode.translation.\(translation.targetLanguage)")
        case .failed:
            // Quietly: what was tried and what it cost, nothing to act on.
            Text(verbatim: "\(language) — \(String(localized: "Failed")) · \(AppModel.failureCharge(translation))")
                .font(.caption)
                .foregroundStyle(Theme.Colors.muted)
                .accessibilityIdentifier("episode.translation.failed")
        default:
            HStack(spacing: Theme.Spacing.sm) {
                ProgressView().controlSize(.small).frame(width: 20)
                Text(language).foregroundStyle(Theme.Colors.foreground)
                Text(Self.statusText(translation.status)).foregroundStyle(Theme.Colors.muted)
                Spacer()
            }
            .font(.subheadline)
            .frame(minHeight: Theme.minTarget)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("episode.translation.inProgress")
        }
    }

    /// "12 min", "3 min left" or "Played": this phone's position when it has a newer one.
    private func detail(_ translation: EpisodeTranslation, playable: SourcedEpisode?) -> String {
        let local = playable.flatMap { model.progress(of: $0) }
        let played = local?.played ?? translation.completed
        let position = local?.positionMs ?? translation.progressMs
        if played { return String(localized: "Played") }
        guard let duration = translation.durationMs, duration > 0 else { return "" }
        if position > 0, position < duration { return String(localized: "\(ProgressText.length(duration - position)) left") }
        return ProgressText.length(duration)
    }

    static func statusText(_ status: EpisodeTranslation.Status) -> String {
        switch status {
        case .translating: String(localized: "Translating…")
        case .narrating: String(localized: "Narrating…")
        case .assembling, .other: String(localized: "Finishing up…")
        case .complete: ""
        case .failed: String(localized: "Failed")
        }
    }
}

/// Ordering a translation: the language, the voice, the exact price for this episode, the
/// server's personal-use notice, then a confirmation of the price before anything is charged.
struct TranslateEpisodeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: SourcedEpisode
    /// The translation ordered (or the one already made, then `true`).
    let ordered: (EpisodeTranslation, Bool) -> Void

    @State private var choices: TranslationChoices?
    @State private var language = ""
    @State private var voice = ""
    @State private var quote: TranslationQuote?
    @State private var quoting = false
    @State private var ordering = false
    @State private var isConfirming = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("It's translated from the transcript the podcast publishes, then narrated in the voice you pick.")
                        .font(.footnote)
                        .foregroundStyle(Theme.Colors.muted)
                }
                if let choices {
                    Section {
                        Picker("Language", selection: $language) {
                            ForEach(choices.languages(preferring: AppModel.summaryLanguage)) { language in
                                Text(AppModel.languageName(language.code, label: language.label)).tag(language.code)
                            }
                        }
                        .accessibilityIdentifier("translate.language")
                        let voices = choices.voices(for: language)
                        if voices.isEmpty {
                            LabeledContent("Voice") { Text("No voice for this language yet.").foregroundStyle(Theme.Colors.muted) }
                        } else {
                            Picker("Voice", selection: $voice) {
                                ForEach(voices) { voice in
                                    Text(voice.displayName).tag(voice.id)
                                }
                            }
                            .accessibilityIdentifier("translate.voice")
                        }
                    }
                    Section {
                        if quoting {
                            HStack { Spacer(); ProgressView(); Spacer() }
                        } else if let quote {
                            LabeledContent("Price") {
                                Text(AppModel.price(micro: quote.quotedPriceMicro, currency: quote.currency))
                                    .font(.headline)
                                    .foregroundStyle(Theme.Colors.foreground)
                                    .accessibilityIdentifier("translate.price")
                            }
                            Text("\(Int(quote.charCount)) characters · charged to your family's credit")
                                .font(.footnote).foregroundStyle(Theme.Colors.muted)
                            Text("The price shown is the most you pay. You pay only for what is actually made.")
                                .font(.footnote).foregroundStyle(Theme.Colors.muted)
                        }
                    } footer: {
                        // The server's personal-use sentence, as it sends it.
                        if let quote, !quoting { Text(quote.shownNotice).accessibilityIdentifier("translate.notice") }
                    }
                } else if error == nil {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.Colors.error).accessibilityIdentifier("translate.error")
                    }
                }
            }
            .navigationTitle("Translate this episode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        isConfirming = true
                    } label: {
                        if ordering { ProgressView() } else { Text("Translate") }
                    }
                    .disabled(quote == nil || quoting || ordering)
                    .accessibilityIdentifier("translate.order")
                }
            }
            .confirmationDialog(confirmTitle, isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Translate") { Task { await order() } }
                    .accessibilityIdentifier("translate.confirm")
            } message: {
                Text("Paid from your family's credit.")
            }
        }
        .task { await load() }
        // Every change of language or voice asks for a new price; the old one is never ordered.
        .task(id: "\(language)|\(voice)") { await requote() }
        .onChange(of: language) {
            let voices = choices?.voices(for: language) ?? []
            if !voices.contains(where: { $0.id == voice }) { voice = voices.first?.id ?? "" }
        }
    }

    private var confirmTitle: String {
        guard let quote else { return "" }
        return String(localized: "Translate for \(AppModel.price(micro: quote.quotedPriceMicro, currency: quote.currency))?")
    }

    private func load() async {
        do {
            let loaded = try await model.translationChoices(item)
            choices = loaded
            let first = loaded.languages(preferring: AppModel.summaryLanguage).first?.code ?? ""
            language = first
            voice = loaded.voices(for: first).first?.id ?? ""
        } catch {
            self.error = AppModel.translationMessage(for: error, fallback: String(localized: "Couldn't price this translation."))
        }
    }

    private func requote() async {
        quote = nil
        guard !language.isEmpty, !voice.isEmpty else { return }
        quoting = true
        defer { quoting = false }
        error = nil
        do {
            let fresh = try await model.quoteTranslation(item, language: language, voice: voice)
            guard !Task.isCancelled else { return }
            quote = fresh
        } catch {
            guard !Task.isCancelled else { return }
            self.error = AppModel.translationMessage(for: error, fallback: String(localized: "Couldn't price this translation."))
        }
    }

    private func order() async {
        ordering = true
        defer { ordering = false }
        error = nil
        do {
            // An answer for a translation the family already had is the one made before.
            let before = Set((try? await model.translations(item))?.map(\.id) ?? [])
            let made = try await model.translate(item, language: language, voice: voice)
            ordered(made, before.contains(made.id))
            dismiss()
        } catch {
            self.error = AppModel.translationMessage(for: error, fallback: String(localized: "Couldn't start that translation."))
        }
    }
}
