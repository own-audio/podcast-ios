import Foundation

// Translated episodes: own.audio's hosted service (discovery's `modules.translation`), under
// `/api/v2/translation`. The server translates the transcript the show publishes and reads it
// in a synthetic voice; a translation belongs to the household and plays as an item of its own.
// Voices and languages are narration's (`/api/v2/narration/…`).

/// One translation of an episode, finished or still being made.
public struct EpisodeTranslation: Decodable, Sendable, Equatable, Identifiable {
    /// Where the job is. Unknown values (a newer server) read as `.other`.
    public enum Status: Sendable, Equatable {
        case translating, narrating, assembling, complete, failed
        case other(String)

        init(_ raw: String) {
            switch raw {
            case "translating": self = .translating
            case "narrating": self = .narrating
            case "assembling": self = .assembling
            case "complete": self = .complete
            case "failed": self = .failed
            default: self = .other(raw)
            }
        }

        /// Still being made: worth asking again in a few seconds.
        public var isInProgress: Bool {
            switch self {
            case .complete, .failed: false
            default: true
            }
        }
    }

    public let id: String
    public let episodeId: String
    public let sourceLanguage: String
    public let targetLanguage: String
    public let voiceProfileId: String
    public let status: Status
    /// Set once complete: a stream the server signs.
    public let streamUrl: URL?
    public let durationSecs: Int?
    /// The household's position in it, shared by everyone in the family.
    public let progressSecs: Double
    public let completed: Bool
    /// Always true today; shown as "machine translation" wherever it is listed or played.
    public let machineTranslated: Bool
    /// The server's personal-use sentence, in the request's language; shown as it comes.
    public let notice: String
    public let quotedPriceMicro: Int64
    /// What was charged in the end; nil until charged (and for a failure that cost nothing).
    public let chargedPriceMicro: Int64?
    public let currency: String
    public let error: String?

    enum CodingKeys: String, CodingKey {
        // Matched after the decoder turns snake_case into camelCase.
        case id, status, completed, notice, currency, error
        case episodeId
        case sourceLanguage
        case targetLanguage
        case voiceProfileId
        case streamUrl
        case durationSecs
        case progressSecs
        case machineTranslated
        case quotedPriceMicro
        case chargedPriceMicro
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        episodeId = try c.decode(String.self, forKey: .episodeId)
        sourceLanguage = try c.decodeIfPresent(String.self, forKey: .sourceLanguage) ?? ""
        targetLanguage = try c.decode(String.self, forKey: .targetLanguage)
        voiceProfileId = try c.decodeIfPresent(String.self, forKey: .voiceProfileId) ?? ""
        status = Status(try c.decode(String.self, forKey: .status))
        streamUrl = try c.decodeIfPresent(String.self, forKey: .streamUrl).flatMap(URL.init(string:))
        durationSecs = try c.decodeIfPresent(Int.self, forKey: .durationSecs)
        progressSecs = try c.decodeIfPresent(Double.self, forKey: .progressSecs) ?? 0
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        machineTranslated = try c.decodeIfPresent(Bool.self, forKey: .machineTranslated) ?? true
        notice = try c.decodeIfPresent(String.self, forKey: .notice) ?? ""
        quotedPriceMicro = try c.decodeIfPresent(Int64.self, forKey: .quotedPriceMicro) ?? 0
        chargedPriceMicro = try c.decodeIfPresent(Int64.self, forKey: .chargedPriceMicro)
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "USD"
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }

    /// Ready to play.
    public var isPlayable: Bool { status == .complete }
    public var durationMs: Int64? { durationSecs.map { Int64($0) * 1000 } }
    public var progressMs: Int64 { Int64((progressSecs * 1000).rounded()) }
}

/// What a translation would cost: exact, from the transcript. Asking is free.
public struct TranslationQuote: Decodable, Sendable, Equatable {
    public let charCount: Int64
    /// The most the translation can charge, in micro-units of `currency`.
    public let quotedPriceMicro: Int64
    public let currency: String
    /// The older English sentence; `personalUseNotice` replaces it where the server sends one.
    public let notice: String
    public let personalUseNotice: String?

    enum CodingKeys: String, CodingKey {
        case currency, notice
        case charCount
        case quotedPriceMicro
        case personalUseNotice
    }

    /// The sentence the confirm step shows.
    public var shownNotice: String { personalUseNotice ?? notice }
}

/// A language the server can read in (one with at least one voice).
public struct NarrationLanguage: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public let code: String
    /// In English, from the server; the app names it in the listener's language when it can.
    public let label: String
    public var id: String { code }

    public init(code: String, label: String) {
        self.code = code
        self.label = label
    }
}

/// A voice that reads a translation.
public struct NarrationVoice: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    public let language: String
    public let gender: String
    /// About what an hour of finished audio costs, in cents.
    public let pricePerHourCents: Int64?
    /// The voice model it belongs to (`chirp3_hd`, …); absent on servers with only one.
    public let tier: String?

    enum CodingKeys: String, CodingKey {
        case id, language, gender, tier
        case displayName
        case pricePerHourCents
    }

    public init(id: String, displayName: String, language: String, gender: String, pricePerHourCents: Int64? = nil, tier: String? = nil) {
        self.id = id
        self.tier = tier
        self.displayName = displayName
        self.language = language
        self.gender = gender
        self.pricePerHourCents = pricePerHourCents
    }
}

/// A voice model the server reads with: Chirp 3: HD by default, and Gemini's Preview models
/// where the operator turned them on.
public struct VoiceTier: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    /// A Preview model: Google may change it or withdraw it.
    public let preview: Bool
    /// What a quote without `voice_tier` uses.
    public let isDefault: Bool
    public let languages: [Language]

    public struct Language: Decodable, Sendable, Equatable {
        public let language: String
        /// About what an hour of finished audio costs the family, in cents.
        public let pricePerHourCents: Int64
        /// The same passage read by every model, on the website; absent for some languages.
        public let sampleUrl: URL?
    }

    enum CodingKeys: String, CodingKey {
        case id, label, preview, languages
        case isDefault = "default"
    }

    public init(id: String, label: String, preview: Bool, isDefault: Bool, languages: [Language]) {
        self.id = id
        self.label = label
        self.preview = preview
        self.isDefault = isDefault
        self.languages = languages
    }

    public func language(_ code: String) -> Language? {
        languages.first { $0.language == code }
    }
}

/// Why the server refused paid work, read from the problem's `code` (never from its English
/// text), with the status as a fallback for servers that send no code.
public enum PaidWorkRefusal: Equatable, Sendable {
    case insufficientCredit
    case dailyCapReached
    case tooManyJobs
    case emailUnverified
    case notAllowed
    case unavailable
    /// Another 400/422, with the server's own sentence (no transcript, the same language twice).
    case badRequest(String?)

    /// The family's daily limit for paid work, in micro-units, when the refusal says it.
    public static func dailyCapMicro(of error: Error) -> Int64? {
        guard case .problem(let p)? = error as? OwnAudioError, p.code == "daily_cap_reached" else { return nil }
        return p.dailyCapMicro
    }

    public init?(_ error: Error) {
        guard case .problem(let p)? = error as? OwnAudioError else {
            switch OwnAudioError.status(of: error) {
            case 402: self = .insufficientCredit
            case 403: self = .notAllowed
            case 501: self = .unavailable
            default: return nil
            }
            return
        }
        switch p.code {
        case "insufficient_credit": self = .insufficientCredit
        case "daily_cap_reached": self = .dailyCapReached
        case "too_many_jobs": self = .tooManyJobs
        case "email_unverified": self = .emailUnverified
        case "feature_unavailable", "not_implemented": self = .unavailable
        default:
            switch p.status {
            case 402: self = .insufficientCredit
            case 403: self = .notAllowed
            case 501: self = .unavailable
            case 400, 422: self = .badRequest(p.detail)
            default: return nil
            }
        }
    }
}

extension OwnAudioClient {
    private struct TranslationBody: Encodable {
        let targetLanguage: String
        let voiceProfileId: String
        /// Left out for the default model, so older servers see what they always did.
        let voiceTier: String?
    }

    /// Whether the server translates episodes (`/.well-known/own-audio` → `modules.translation`).
    public func offersTranslation() async -> Bool {
        (try? await discovery())?.has(module: "translation") ?? false
    }

    /// What this server is and has switched on, asked again now.
    public func discovery() async throws -> Discovery {
        try await Self.discover(host: host, session: session)
    }

    /// The household's translations of an episode, newest first; failed ones included.
    public func translations(episodeId: String) async throws -> [EpisodeTranslation] {
        try await call("GET", "translation/episodes/\(episodeId)", body: Optional<Empty>.none)
    }

    /// Every translation of a show's episodes the family has, newest first, failed ones
    /// included: a show's list marks its translated episodes from one request.
    public func translations(feedId: String) async throws -> [EpisodeTranslation] {
        try await call("GET", "translation/feeds/\(feedId)", body: Optional<Empty>.none)
    }

    /// How many translations unfollowing the show would delete with it.
    public func translationCount(feedId: String) async throws -> Int {
        struct Count: Decodable { let count: Int }
        let answer: Count = try await call("GET", "translation/feeds/\(feedId)/count", body: Optional<Empty>.none)
        return answer.count
    }

    /// What translating the episode into `language` with `voice` would cost. Free.
    public func quoteTranslation(episodeId: String, language: String, voice: String, tier: String? = nil) async throws -> TranslationQuote {
        try await call("POST", "translation/episodes/\(episodeId)/quote", body: TranslationBody(targetLanguage: language, voiceProfileId: voice, voiceTier: tier))
    }

    /// Orders the translation, paid from the family's credit (the quote is held until it is
    /// made). Answers the one already made when the same language and voice were ordered before.
    public func translate(episodeId: String, language: String, voice: String, tier: String? = nil) async throws -> EpisodeTranslation {
        try await call("POST", "translation/episodes/\(episodeId)", body: TranslationBody(targetLanguage: language, voiceProfileId: voice, voiceTier: tier))
    }

    /// The languages a translation can be read in.
    public func narrationLanguages() async throws -> [NarrationLanguage] {
        try await call("GET", "narration/languages", body: Optional<Empty>.none)
    }

    /// The default voice model's voices, every language; with `tier` "all", every model's.
    public func narrationVoices(tier: String? = nil) async throws -> [NarrationVoice] {
        try await call("GET", "narration/voices", query: ["tier": tier], body: Optional<Empty>.none)
    }

    /// The voice models this server reads with, each with its price per language.
    public func voiceTiers() async throws -> [VoiceTier] {
        try await call("GET", "narration/voice-tiers", body: Optional<Empty>.none)
    }
}
