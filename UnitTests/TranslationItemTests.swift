import Foundation
import OwnAudioKit
import PodcastLibrary
import Testing
@testable import OwnAudioPodcasts

/// A finished translation plays as an item of its own: the original's show and picture, the
/// translation's id, length and stream, the language in its title, the server's notice as notes.
@Suite("Translated episodes")
struct TranslationItemTests {
    private static func translation(status: String = "complete", charged: String = "null", stream: String = #""https://media.example.com/t1.mp3""#) throws -> EpisodeTranslation {
        let json = #"{"id":"t1","episode_id":"e1","source_language":"en","target_language":"cs","voice_profile_id":"v","voice_tier":"chirp3_hd","status":"\#(status)","char_count":1,"quoted_price_cents":127,"quoted_price_micro":1266300,"charged_price_micro":\#(charged),"currency":"USD","stream_url":\#(stream),"duration_secs":745,"progress_secs":0,"progress_ms":0,"completed":false,"notice":"For personal listening.","machine_translated":true,"translator":"google"}"#
        return try JSONDecoder.ownAudio.decode(EpisodeTranslation.self, from: Data(json.utf8))
    }

    private let original = SourcedEpisode(
        source: .server(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!),
        episode: Episode(id: "e1", showId: "s1", title: "Winter", durationMs: 686_000, imageURL: URL(string: "https://img.example.com/e1.jpg"))
    )

    @Test("a finished translation becomes its own item under the original's show")
    func item() throws {
        let item = try #require(AppModel.translationItem(try Self.translation(), of: original, locale: Locale(identifier: "en")))
        #expect(item.source == original.source)
        #expect(item.episode.key == EpisodeKey.translation(showId: "s1", translationId: "t1"))
        #expect(item.id != original.id)
        #expect(item.episode.title == "Winter (Czech)")
        #expect(item.episode.durationMs == 745_000)
        #expect(item.episode.audioURL?.absoluteString == "https://media.example.com/t1.mp3")
        #expect(item.episode.imageURL == original.episode.imageURL)
        #expect(item.episode.description == "For personal listening.")
        // Not translated again, and no summaries of it: it carries no transcript.
        #expect(item.episode.transcripts.isEmpty)
    }

    @Test("one still being made, or a translation of a translation, is not playable")
    func notPlayable() throws {
        #expect(AppModel.translationItem(try Self.translation(status: "narrating", stream: "null"), of: original) == nil)
        let translated = try #require(AppModel.translationItem(try Self.translation(), of: original))
        #expect(AppModel.translationItem(try Self.translation(), of: translated) == nil)
    }

    @Test("languages are named in the listener's language, capitalised")
    func languageNames() {
        #expect(AppModel.languageName("cs", locale: Locale(identifier: "en")) == "Czech")
        #expect(AppModel.languageName("de", locale: Locale(identifier: "cs")) == "Němčina")
        #expect(AppModel.languageName("zz-unknown", label: "Klingon", locale: Locale(identifier: "en")) == "Klingon")
    }

    @Test("a failed translation says what it cost")
    func failureCharge() throws {
        #expect(AppModel.failureCharge(try Self.translation(status: "failed", stream: "null")) == String(localized: "You haven't been charged."))
        #expect(AppModel.failureCharge(try Self.translation(status: "failed", charged: "500000", stream: "null")).contains("50"), "the amount, in the device's format")
    }

    @Test("refusals read as the catalog's sentences; anything else as the fallback")
    func refusalMessages() {
        let problem = { (status: Int, code: String, detail: String?) -> Error in
            let detail = detail.map { #","detail":"\#($0)""# } ?? ""
            let json = #"{"type":"x","title":"x","status":\#(status),"code":"\#(code)"\#(detail)}"#
            return OwnAudioError.problem(try! JSONDecoder.ownAudio.decode(Problem.self, from: Data(json.utf8)))
        }
        #expect(AppModel.translationMessage(for: problem(402, "insufficient_credit", nil), fallback: "x") == String(localized: "There isn't enough credit in the family for this."))
        #expect(AppModel.translationMessage(for: problem(409, "daily_cap_reached", nil), fallback: "x") == String(localized: "Today's limit for paid work is reached. Try again tomorrow."))
        #expect(AppModel.translationMessage(for: problem(429, "too_many_jobs", nil), fallback: "x") == String(localized: "A narration or translation is already being made for your family. Wait for it to finish."))
        #expect(AppModel.translationMessage(for: problem(400, "bad_request", "source and target language must differ"), fallback: "x") == "source and target language must differ")
        #expect(AppModel.translationMessage(for: OwnAudioError.network, fallback: "fallback") == "fallback")
    }

    @Test("only languages with a voice are offered, the listener's own first")
    func choices() {
        let choices = TranslationChoices(
            languages: [.init(code: "cs", label: "Czech"), .init(code: "en", label: "English"), .init(code: "pl", label: "Polish")],
            voices: [.init(id: "en-1", displayName: "Ann", language: "en", gender: "female"), .init(id: "cs-1", displayName: "Karel", language: "cs", gender: "male")]
        )
        #expect(choices.languages(preferring: "en").map(\.code) == ["en", "cs"])
        #expect(choices.voices(for: "cs").map(\.id) == ["cs-1"])
        #expect(choices.voices(for: "pl").isEmpty)
    }
}
