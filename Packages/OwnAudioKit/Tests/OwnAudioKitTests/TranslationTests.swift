import Foundation
import Testing

@testable import OwnAudioKit

@Suite("Translations")
struct TranslationTests {
    private let host = URL(string: "https://podcasts.example.com")!

    private func client(_ handler: @escaping @Sendable (URLRequest) -> MockURLProtocol.StubbedResponse) async -> (OwnAudioClient, MockURLProtocol.StubbedSession) {
        let mock = await MockURLProtocol.makeStubbedSession(handler)
        let tokens = TokenSession(Tokens(accessToken: "a", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600), scope: ""))
        return (OwnAudioClient(host: host, tokens: tokens, session: mock.urlSession), mock)
    }

    private static func json(_ text: String, status: Int = 200) -> MockURLProtocol.StubbedResponse {
        .init(statusCode: status, body: Data(text.utf8), headers: ["Content-Type": "application/json"])
    }

    /// As canary answered on 2026-12-06, one in progress and one finished.
    static let list = #"""
    [{"id":"t2","episode_id":"e1","source_language":"en","target_language":"cs","voice_profile_id":"cs-CZ-Chirp3-HD-Charon","voice_tier":"chirp3_hd","status":"narrating","char_count":11946,"quoted_price_cents":127,"charged_price_cents":null,"quoted_price_micro":1266300,"charged_price_micro":null,"currency":"USD","error":null,"stream_url":null,"duration_secs":null,"duration_ms":null,"progress_secs":0.0,"progress_ms":0,"completed":false,"notice":"Vychází z původního díla, k osobnímu poslechu.","machine_translated":true,"translator":"google"},
     {"id":"t1","episode_id":"e1","source_language":"en","target_language":"de","voice_profile_id":"de-DE-Chirp3-HD-Aoede","voice_tier":"chirp3_hd","status":"complete","char_count":11946,"quoted_price_cents":127,"charged_price_cents":120,"quoted_price_micro":1266300,"charged_price_micro":1200000,"currency":"USD","error":null,"stream_url":"https://media.example.com/t1.mp3?sig=x","duration_secs":745,"duration_ms":745000,"progress_secs":12.5,"progress_ms":12500,"completed":false,"notice":"Based on the original work, for personal listening.","machine_translated":true,"translator":"google","some_new_field":1},
     {"id":"t0","episode_id":"e1","source_language":"en","target_language":"fr","voice_profile_id":"fr-FR-Chirp3-HD-Aoede","voice_tier":"chirp3_hd","status":"queued_somewhere_new","char_count":1,"quoted_price_cents":1,"quoted_price_micro":1,"currency":"USD","progress_secs":0,"progress_ms":0,"completed":false,"notice":"","machine_translated":true,"translator":"google"}]
    """#

    @Test("an episode's translations decode, in progress, finished and unknown statuses alike")
    func listDecodes() async throws {
        let (client, mock) = await client { _ in Self.json(Self.list) }
        let items = try await client.translations(episodeId: "e1")
        #expect(await mock.requestLog().first?.url?.path == "/api/v2/translation/episodes/e1")
        #expect(items.map(\.id) == ["t2", "t1", "t0"])
        #expect(items[0].status == .narrating && items[0].status.isInProgress && !items[0].isPlayable)
        #expect(items[0].streamUrl == nil && items[0].durationMs == nil)
        let done = items[1]
        #expect(done.isPlayable && !done.status.isInProgress)
        #expect(done.streamUrl?.host() == "media.example.com")
        #expect(done.durationMs == 745_000 && done.progressMs == 12_500)
        #expect(done.chargedPriceMicro == 1_200_000 && done.machineTranslated)
        #expect(done.notice.hasPrefix("Based on"))
        #expect(items[2].status == .other("queued_somewhere_new") && items[2].status.isInProgress)
    }

    @Test("a quote sends the language and voice in snake case and reads the personal-use notice")
    func quote() async throws {
        let (client, mock) = await client { _ in
            Self.json(#"{"char_count":11946,"tts_char_count":13141,"expansion":1.1,"voice_tier":"chirp3_hd","voice_tier_preview":false,"tts_audio_tokens":0,"translation_cost_cents":24,"tts_cost_cents":40,"quoted_price_cents":127,"translation_price_micro":477800,"narration_price_micro":788500,"preparation_price_micro":0,"quoted_price_micro":1266300,"currency":"USD","notice":"Translated audio is generated for your personal listening only.","personal_use_notice":"Tento překlad vychází z původního díla."}"#)
        }
        let quote = try await client.quoteTranslation(episodeId: "e1", language: "cs", voice: "cs-CZ-Chirp3-HD-Charon")
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "POST" && request.url?.path == "/api/v2/translation/episodes/e1/quote")
        let body = try #require(try JSONSerialization.jsonObject(with: Self.body(request)) as? [String: String])
        #expect(body == ["target_language": "cs", "voice_profile_id": "cs-CZ-Chirp3-HD-Charon"])
        #expect(quote.quotedPriceMicro == 1_266_300 && quote.charCount == 11946 && quote.currency == "USD")
        #expect(quote.shownNotice == "Tento překlad vychází z původního díla.")
    }

    @Test("an older quote without the personal-use notice falls back to the plain one")
    func quoteFallback() async throws {
        let (client, _) = await client { _ in Self.json(#"{"char_count":1,"quoted_price_micro":100,"currency":"USD","notice":"For personal listening."}"#) }
        let quote = try await client.quoteTranslation(episodeId: "e1", language: "cs", voice: "v")
        #expect(quote.shownNotice == "For personal listening.")
    }

    @Test("ordering posts to the episode and answers the new translation")
    func order() async throws {
        let (client, mock) = await client { _ in
            Self.json(#"{"id":"t9","episode_id":"e1","source_language":"en","target_language":"cs","voice_profile_id":"v","voice_tier":"chirp3_hd","status":"translating","char_count":1,"quoted_price_cents":1,"quoted_price_micro":1,"currency":"USD","progress_secs":0,"progress_ms":0,"completed":false,"notice":"n","machine_translated":true,"translator":"google"}"#, status: 201)
        }
        let made = try await client.translate(episodeId: "e1", language: "cs", voice: "v")
        #expect(made.id == "t9" && made.status == .translating)
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "POST" && request.url?.path == "/api/v2/translation/episodes/e1")
    }

    @Test("refusals are read from the problem's code, the status only as a fallback", arguments: [
        (402, "insufficient_credit", PaidWorkRefusal.insufficientCredit),
        (409, "daily_cap_reached", .dailyCapReached),
        (429, "too_many_jobs", .tooManyJobs),
        (403, "email_unverified", .emailUnverified),
        (403, "forbidden", .notAllowed),
        (402, "payment_required", .insufficientCredit),
        (400, "bad_request", .badRequest("source and target language must differ")),
    ])
    func refusals(status: Int, code: String, expected: PaidWorkRefusal) async throws {
        let (client, _) = await client { _ in
            Self.json(#"{"type":"urn:own-audio:problem:\#(code)","title":"x","status":\#(status),"code":"\#(code)","detail":"source and target language must differ"}"#, status: status)
        }
        do {
            _ = try await client.translate(episodeId: "e1", language: "en", voice: "v")
            Issue.record("expected a refusal")
        } catch {
            #expect(PaidWorkRefusal(error) == expected)
        }
    }

    @Test("a bare 402 without problem details is still not enough credit; a network error is no refusal")
    func bareStatuses() {
        #expect(PaidWorkRefusal(OwnAudioError.http(402)) == .insufficientCredit)
        #expect(PaidWorkRefusal(OwnAudioError.http(501)) == .unavailable)
        #expect(PaidWorkRefusal(OwnAudioError.network) == nil)
    }

    @Test("languages and voices decode from narration's lists")
    func voices() async throws {
        let (client, _) = await client { request in
            switch request.url?.path {
            case "/api/v2/narration/languages":
                Self.json(#"[{"code":"cs","label":"Czech"},{"code":"en","label":"English"}]"#)
            case "/api/v2/narration/voices":
                Self.json(#"[{"id":"cs-CZ-Chirp3-HD-Charon","display_name":"Karel","language":"cs","gender":"male","preview_url":null,"cost_per_million_chars_cents":3000,"tier":"chirp3_hd","tier_preview":false,"price_per_hour_cents":355}]"#)
            default:
                Self.json("{}", status: 404)
            }
        }
        #expect(try await client.narrationLanguages().map(\.code) == ["cs", "en"])
        let voice = try #require(try await client.narrationVoices().first)
        #expect(voice.displayName == "Karel" && voice.language == "cs" && voice.pricePerHourCents == 355)
    }

    @Test("the translation module comes from discovery")
    func module() async throws {
        let (on, _) = await client { _ in Self.json(Self.discovery(#"{"translation":true,"narration":true}"#)) }
        #expect(await on.offersTranslation())
        let (off, _) = await client { _ in Self.json(Self.discovery(#"{"translation":false}"#)) }
        #expect(await off.offersTranslation() == false)
        let (old, _) = await client { _ in Self.json(Self.discovery(nil)) }
        #expect(await old.offersTranslation() == false)
    }

    @Test("a translation's position goes to its own progress kind")
    func progressKind() async throws {
        let (client, mock) = await client { _ in
            Self.json(#"{"applied":true,"progress":{"kind":"translation","id":"t1","position_ms":5000,"finished":false,"updated_at":"2026-12-06T10:00:00Z"}}"#)
        }
        _ = try? await client.saveProgress(.translation, id: "t1", positionMs: 5000)
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "PUT" && request.url?.path == "/api/v2/me/progress/translation/t1")
    }

    @Test("a quote names the voice model only when one was picked")
    func quoteTier() async throws {
        let (client, mock) = await client { _ in Self.json(#"{"char_count":1,"quoted_price_micro":100,"currency":"USD","notice":"n"}"#) }
        _ = try await client.quoteTranslation(episodeId: "e1", language: "en", voice: "en-g", tier: "gemini_flash")
        _ = try await client.quoteTranslation(episodeId: "e1", language: "en", voice: "en-1")
        let bodies = try await mock.requestLog().map { try #require(try JSONSerialization.jsonObject(with: Self.body($0)) as? [String: String]) }
        #expect(bodies[0]["voice_tier"] == "gemini_flash")
        #expect(bodies[1]["voice_tier"] == nil && bodies[1].count == 2)
    }

    @Test("voice models, and every model's voices")
    func tiers() async throws {
        let (client, mock) = await client { request in
            request.url?.path.hasSuffix("voice-tiers") == true
                ? Self.json(#"[{"id":"chirp3_hd","label":"Chirp 3: HD","model":null,"preview":false,"default":true,"languages":[{"language":"en","price_per_hour_cents":110,"price_per_million_chars_cents":3200,"sample_url":"https://www.own.audio/samples/voices/en-chirp3-hd.mp3"}]}]"#)
                : Self.json(#"[{"id":"en-g","display_name":"Kore","language":"en","gender":"female","price_per_hour_cents":90,"tier":"gemini_flash","tier_preview":true}]"#)
        }
        let tiers = try await client.voiceTiers()
        #expect(tiers.map(\.id) == ["chirp3_hd"] && tiers[0].isDefault && tiers[0].language("en")?.pricePerHourCents == 110)
        let voices = try await client.narrationVoices(tier: "all")
        #expect(voices.first?.tier == "gemini_flash")
        let urls = await mock.requestLog().compactMap(\.url)
        #expect(urls[0].path == "/api/v2/narration/voice-tiers")
        #expect(urls[1].path == "/api/v2/narration/voices" && urls[1].query == "tier=all")
    }

    @Test("the daily limit's figure is kept from the refusal")
    func dailyCap() async throws {
        let (client, _) = await client { _ in
            Self.json(#"{"type":"urn:own-audio:problem:daily_cap_reached","title":"Conflict","status":409,"code":"daily_cap_reached","spent_today_micro":4900000,"daily_cap_micro":5000000}"#, status: 409)
        }
        do {
            _ = try await client.translate(episodeId: "e1", language: "cs", voice: "v")
            Issue.record("expected a refusal")
        } catch {
            #expect(PaidWorkRefusal(error) == .dailyCapReached)
            #expect(PaidWorkRefusal.dailyCapMicro(of: error) == 5_000_000)
        }
    }

    private static func body(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    static func discovery(_ modules: String?) -> String {
        let modules = modules.map { #","modules":\#($0)"# } ?? ""
        return #"{"id":"s1","name":"own.audio","edition":"hosted","version":"1.0.12","api":[{"version":2,"path":"/api/v2","revision":1,"status":"stable"}],"auth":{"password":true,"providers":[],"device_grant":true,"totp":true,"password_reset":true},"addresses":[],"limits":{"list_limit_default":100,"list_limit_max":500}\#(modules)}"#
    }
}

/// Against a real server with `modules.translation` (the hosted service's canary): reads only,
/// and quotes, which are free. It never orders a translation.
///
/// ```
/// OWNAUDIO_HOST=… OWNAUDIO_EMAIL=… OWNAUDIO_ACCOUNT_PASSWORD=… swift test --filter LiveTranslation
/// ```
@Suite("Live translations", .enabled(if: LiveConfig.current != nil))
struct LiveTranslationTests {
    @Test("an episode with a transcript lists its translations and gets a quote; a finished one streams")
    func listQuotePlay() async throws {
        let config = try #require(LiveConfig.current)
        let tokens = try await OwnAudioClient.signIn(host: config.host, email: config.email, password: config.password, device: .init(name: "OwnAudioKit live test"))
        let client = OwnAudioClient(host: config.host, tokens: TokenSession(tokens))
        defer { Task { await client.signOut() } }
        guard await client.offersTranslation() else { return }

        var withTranscript: [PodcastEpisode] = []
        for podcast in try await client.podcasts().items {
            withTranscript += try await client.episodes(podcastId: podcast.id, limit: 20).items.filter { $0.transcriptUrl != nil }
            if withTranscript.count >= 3 { break }
        }
        let episode = try #require(withTranscript.first, "no episode with a transcript on this server")
        _ = try await client.translations(episodeId: episode.id)

        let languages = try await client.narrationLanguages()
        let voices = try await client.narrationVoices()
        #expect(!languages.isEmpty && !voices.isEmpty)
        // One of two languages differs from the show's own.
        var quoted: TranslationQuote?
        for code in ["cs", "de"] {
            guard let voice = voices.first(where: { $0.language == code }) else { continue }
            do {
                quoted = try await client.quoteTranslation(episodeId: episode.id, language: code, voice: voice.id)
                break
            } catch {
                #expect(PaidWorkRefusal(error) != nil, "a refusal the app can read")
            }
        }
        let quote = try #require(quoted)
        #expect(quote.quotedPriceMicro > 0 && quote.charCount > 0 && !quote.shownNotice.isEmpty)

        for candidate in withTranscript {
            guard let done = try await client.translations(episodeId: candidate.id).first(where: \.isPlayable) else { continue }
            #expect(done.streamUrl != nil && (done.durationSecs ?? 0) > 0 && done.machineTranslated && !done.notice.isEmpty)
            let info = try await client.playbackInfo(kind: "translation", id: done.id, capabilities: PlaybackCapabilities())
            #expect(info.url.scheme == "https")
            _ = try await client.progress(.translation, id: done.id)
            return
        }
    }
}
