import Foundation
import OwnAudioKit
import PodcastLibrary

/// The languages a server reads translations in, and its voices for each.
struct TranslationChoices: Sendable, Equatable {
    var languages: [NarrationLanguage]
    var voices: [NarrationVoice]
    /// The voice models, when the server offers more than one; empty otherwise, and then every
    /// voice is the default model's.
    var tiers: [VoiceTier] = []

    var defaultTier: String? { (tiers.first(where: \.isDefault) ?? tiers.first)?.id }

    /// The language's voices of one model; `tier` nil (or one model only) means the default's.
    func voices(for language: String, tier: String? = nil) -> [NarrationVoice] {
        let tier = tier ?? defaultTier
        return voices.filter { $0.language == language && (tier == nil || ($0.tier ?? defaultTier) == tier) }
    }

    /// The models that read this language, in the server's order.
    func tiers(for language: String) -> [VoiceTier] {
        tiers.filter { $0.language(language) != nil && !voices(for: language, tier: $0.id).isEmpty }
    }

    /// Only languages that have a voice in some model, the listener's own first.
    func languages(preferring preferred: String) -> [NarrationLanguage] {
        let voiced = languages.filter { code in voices.contains { $0.language == code.code } }
        return voiced.filter { $0.code == preferred } + voiced.filter { $0.code != preferred }
    }
}

// MARK: - Translated episodes (own.audio's hosted service)

/// An own.audio server can translate an episode that has a transcript and read it in a
/// synthetic voice, paid from the family's credit. The translation then plays as an item of its
/// own (`EpisodeKey.translation`), with its position kept on the server for the whole family.
extension AppModel {
    private func ownAudioSource(for item: SourcedEpisode) -> OwnAudioPodcastSource? {
        guard case .server = item.source else { return nil }
        return source(item.source) as? OwnAudioPodcastSource
    }

    /// An episode with a transcript on an own.audio server whose discovery lists the
    /// `translation` module. The original only: a translation is not translated again.
    func offersTranslation(_ item: SourcedEpisode) async -> Bool {
        guard case .server(let id) = item.source, item.episode.key.translationId == nil,
              !item.episode.transcripts.isEmpty, let source = ownAudioSource(for: item) else { return false }
        if let known = translationServers[id] { return known }
        let offered = await source.learnModules().contains(.translation)
        translationServers[id] = offered
        return offered
    }

    /// The family's translations of the episode, newest first, failed ones included.
    func translations(_ item: SourcedEpisode) async throws -> [EpisodeTranslation] {
        guard let source = ownAudioSource(for: item) else { return [] }
        return try await source.client.translations(episodeId: item.episode.key.episodeId)
    }

    func translationChoices(_ item: SourcedEpisode) async throws -> TranslationChoices {
        guard case .server(let id) = item.source, let source = ownAudioSource(for: item) else { throw SourceError.unsupported }
        if let known = translationChoicesByServer[id] { return known }
        async let languages = source.client.narrationLanguages()
        // A server without the list has one model only, and says so by not answering.
        let tiers = (try? await source.client.voiceTiers()) ?? []
        let voices = try await source.client.narrationVoices(tier: tiers.count > 1 ? "all" : nil)
        let choices = TranslationChoices(languages: try await languages, voices: voices, tiers: tiers.count > 1 ? tiers : [])
        translationChoicesByServer[id] = choices
        return choices
    }

    /// The languages each episode of an own.audio show is translated into, finished ones only:
    /// one request marks the whole list. Empty without the module, or when it can't be asked.
    func translatedLanguages(_ show: SourcedShow) async -> [String: [String]] {
        guard case .server(let id) = show.source, let source = source(show.source) as? OwnAudioPodcastSource else { return [:] }
        if translationServers[id] == nil { translationServers[id] = await source.learnModules().contains(.translation) }
        guard translationServers[id] == true, let all = try? await source.client.translations(feedId: show.show.id) else { return [:] }
        var out: [String: [String]] = [:]
        for translation in all where translation.isPlayable {
            out[translation.episodeId, default: []].append(translation.targetLanguage)
        }
        return out.mapValues { Array(Set($0)).sorted() }
    }

    /// How many of the family's translations unfollowing the show deletes with it.
    func translationCount(_ show: SourcedShow) async -> Int {
        guard case .server(let id) = show.source, translationServers[id] == true,
              let source = source(show.source) as? OwnAudioPodcastSource else { return 0 }
        return (try? await source.client.translationCount(feedId: show.show.id)) ?? 0
    }

    /// Forgets the server's voice models, after one was withdrawn.
    func forgetTranslationChoices(_ item: SourcedEpisode) {
        if case .server(let id) = item.source { translationChoicesByServer[id] = nil }
    }

    func quoteTranslation(_ item: SourcedEpisode, language: String, voice: String, tier: String?) async throws -> TranslationQuote {
        guard let source = ownAudioSource(for: item) else { throw SourceError.unsupported }
        return try await source.client.quoteTranslation(episodeId: item.episode.key.episodeId, language: language, voice: voice, tier: tier)
    }

    /// Paid: orders the translation the listener confirmed at the quoted price.
    func translate(_ item: SourcedEpisode, language: String, voice: String, tier: String?) async throws -> EpisodeTranslation {
        guard let source = ownAudioSource(for: item) else { throw SourceError.unsupported }
        return try await source.client.translate(episodeId: item.episode.key.episodeId, language: language, voice: voice, tier: tier)
    }

    /// Plays a finished translation from where the family left it; never added to Up Next.
    func play(_ translation: EpisodeTranslation, of item: SourcedEpisode) async {
        guard let playable = Self.translationItem(translation, of: item) else { return }
        // Where to start is the newer of this phone's position and the family's on the server.
        await play(playable)
    }

    /// The translation as something the player knows: the original's show, picture and date,
    /// its own id, length and stream, the language in the title so the lock screen and the
    /// widget tell it from the original, and the server's personal-use notice as its notes.
    nonisolated static func translationItem(_ translation: EpisodeTranslation, of item: SourcedEpisode, locale: Locale = .current) -> SourcedEpisode? {
        guard translation.isPlayable, item.episode.key.translationId == nil else { return nil }
        let original = item.episode
        let key = EpisodeKey.translation(showId: original.showId, translationId: translation.id)
        let episode = Episode(
            id: key.episodeId, showId: original.showId,
            title: "\(original.title) (\(languageName(translation.targetLanguage, locale: locale)))",
            description: translation.notice.isEmpty ? nil : translation.notice,
            publishedAt: original.publishedAt, durationMs: translation.durationMs,
            audioURL: translation.streamUrl, audioType: nil, imageURL: original.imageURL,
            firstSeenAt: original.firstSeenAt
        )
        return SourcedEpisode(source: item.source, episode: episode)
    }

    func isTranslation(_ item: SourcedEpisode?) -> Bool { item?.episode.key.translationId != nil }

    /// A language by its code, named in the listener's language ("Czech", "čeština" → "Čeština").
    nonisolated static func languageName(_ code: String, label: String? = nil, locale: Locale = .current) -> String {
        guard let name = locale.localizedString(forLanguageCode: code), !name.isEmpty else { return label ?? code.uppercased() }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// An amount in the currency the server named; micro-units, as the ledger keeps them.
    nonisolated static func price(micro: Int64, currency: String) -> String {
        (Double(micro) / 1_000_000).formatted(.currency(code: currency).precision(.fractionLength(2)))
    }

    /// What the listener is told when a quote or an order is refused.
    nonisolated static func translationMessage(for error: Error, fallback: String, currency: String = "USD") -> String {
        switch PaidWorkRefusal(error) {
        case .insufficientCredit:
            String(localized: "There isn't enough credit in the family for this.")
        case .dailyCapReached:
            if let cap = PaidWorkRefusal.dailyCapMicro(of: error) {
                String(localized: "Today's limit for paid work (\(price(micro: cap, currency: currency))) is reached. Try again tomorrow.")
            } else {
                String(localized: "Today's limit for paid work is reached. Try again tomorrow.")
            }
        case .tooManyJobs:
            String(localized: "A narration or translation is already being made for your family. Wait for it to finish.")
        case .emailUnverified:
            String(localized: "Confirm your email address first.")
        case .notAllowed:
            String(localized: "You can't order paid work in this family.")
        case .badRequest(let sentence?):
            // The server's own sentence: the same language twice, no transcript.
            sentence
        case .badRequest(nil), .unavailable, nil:
            fallback
        }
    }

    /// What a failed translation cost: nothing, or the part already made.
    nonisolated static func failureCharge(_ translation: EpisodeTranslation) -> String {
        if let charged = translation.chargedPriceMicro, charged > 0 {
            let amount = price(micro: charged, currency: translation.currency)
            return String(localized: "You were charged \(amount) for the part already made; the rest of the reserved credit was released.")
        }
        return String(localized: "You haven't been charged.")
    }
}
