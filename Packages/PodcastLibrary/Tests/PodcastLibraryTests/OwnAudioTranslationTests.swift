import Foundation
import OwnAudioKit
import Testing

@testable import PodcastLibrary

/// Translated episodes on an own.audio source: the capability, and a translation played as an
/// item of its own whose position goes to the translation, never to the original episode.
@Suite("own.audio translations")
struct OwnAudioTranslationTests {
    private let host = URL(string: "https://podcasts.example.com")!

    private func source(modules: String?) async -> (OwnAudioPodcastSource, MockURLProtocol.StubbedSession) {
        let mock = await MockURLProtocol.makeStubbedSession { request in
            let json = { (status: Int, body: String) in MockURLProtocol.StubbedResponse(statusCode: status, body: Data(body.utf8), headers: ["Content-Type": "application/json"]) }
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case ("GET", "/.well-known/own-audio"):
                let modules = modules.map { #","modules":\#($0)"# } ?? ""
                return json(200, #"{"name":"own.audio","edition":"hosted","version":"1.0.12","api":[{"version":2,"path":"/api/v2","revision":1,"status":"stable"}],"auth":{"password":true,"providers":[],"device_grant":true,"totp":true,"password_reset":true},"addresses":[],"limits":{"list_limit_default":100,"list_limit_max":500}\#(modules)}"#)
            case ("PUT", let path) where path.hasPrefix("/api/v2/me/progress/"):
                let id = path.split(separator: "/").last.map(String.init) ?? ""
                return json(200, #"{"applied":true,"progress":{"kind":"x","id":"\#(id)","position_ms":42000,"finished":false,"updated_at":"2026-12-06T10:00:00Z"}}"#)
            case ("GET", let path) where path.hasPrefix("/api/v2/me/progress/"):
                return json(404, #"{"type":"x","title":"Not Found","status":404,"code":"not_found"}"#)
            case ("POST", "/api/v2/playback-info"):
                return json(200, #"{"decision":"direct","url":"https://media.example.com/t1.mp3?sig=x","expires_at":"2026-12-06T12:00:00Z","reasons":["client_plays_original"]}"#)
            default:
                return json(404, #"{"type":"x","title":"Not Found","status":404,"code":"not_found"}"#)
            }
        }
        let tokens = TokenSession(Tokens(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, scope: ""))
        let client = OwnAudioClient(host: host, tokens: tokens, session: mock.urlSession)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (OwnAudioPodcastSource(client: client, store: ListeningStore(directory: directory)), mock)
    }

    @Test("translation is offered only once discovery says the module is on")
    func capability() async {
        let (on, _) = await source(modules: #"{"translation":true}"#)
        #expect(!on.capabilities.contains(.translation))
        #expect(await on.learnModules().contains(.translation))
        #expect(on.capabilities.contains(.translation))

        let (off, _) = await source(modules: #"{"translation":false,"narration":true}"#)
        #expect(await !off.learnModules().contains(.translation))
        let (old, _) = await source(modules: nil)
        #expect(await !old.learnModules().contains(.translation))
    }

    @Test("a translation key keeps the show and carries the translation's id")
    func key() throws {
        let key = EpisodeKey.translation(showId: "s1", translationId: "t1")
        #expect(key.translationId == "t1" && key.showId == "s1")
        let parsed = try #require(EpisodeKey(key.description))
        #expect(parsed == key && parsed.translationId == "t1")
        #expect(EpisodeKey(showId: "s1", episodeId: "e1").translationId == nil)
    }

    @Test("a translation's position is kept on the phone, then saved under the translation")
    func progress() async throws {
        let (source, mock) = await source(modules: nil)
        let key = EpisodeKey.translation(showId: "s1", translationId: "t1")
        let value = ListeningProgress(positionMs: 42000, played: false, updatedAt: Date(timeIntervalSince1970: 1_796_000_000))
        _ = try await source.saveProgress(value, for: key)
        let put = try #require(await mock.requestLog().first { $0.httpMethod == "PUT" })
        #expect(put.url?.path == "/api/v2/me/progress/translation/t1")
        // Read back from the phone when the server has nothing.
        #expect(try await source.progress(key)?.positionMs == 42000)

        _ = try await source.saveProgress(value, for: EpisodeKey(showId: "s1", episodeId: "e1"))
        let puts = await mock.requestLog().filter { $0.httpMethod == "PUT" }.map { $0.url?.path }
        #expect(puts.last == "/api/v2/me/progress/episode/e1")
    }

    @Test("a translation streams through playback-info with kind translation")
    func playback() async throws {
        let (source, mock) = await source(modules: nil)
        let playback = try await source.playback(.translation(showId: "s1", translationId: "t1"))
        #expect(playback.url.host() == "media.example.com" && playback.isServerFile)
        let request = try #require(await mock.requestLog().first { $0.url?.path == "/api/v2/playback-info" })
        let body = try #require(try JSONSerialization.jsonObject(with: Self.body(request)) as? [String: Any])
        #expect(body["kind"] as? String == "translation" && body["id"] as? String == "t1")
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
}
