import Foundation

/// One show listed in an OPML file: its name and where its feed is.
public struct OPMLFeed: Sendable, Equatable, Hashable {
    public var title: String
    public var feedURL: URL
    public var websiteURL: URL?

    public init(title: String, feedURL: URL, websiteURL: URL? = nil) {
        self.title = title
        self.feedURL = feedURL
        self.websiteURL = websiteURL
    }
}

/// What an OPML file lists: every feed once, in the file's order, folders flattened.
public struct OPMLDocument: Sendable, Equatable {
    public var title: String?
    public var feeds: [OPMLFeed]

    public init(title: String? = nil, feeds: [OPMLFeed]) {
        self.title = title
        self.feeds = feeds
    }
}

public enum OPMLError: Error, Sendable, Equatable {
    /// XML, but not OPML (an RSS feed, an HTML page).
    case notOPML
    /// Not XML that can be read, even after the usual repair.
    case malformed
    /// OPML with no feed in it.
    case noFeeds
}

/// Reads the subscription lists other podcast apps export (OPML 1.0 and 2.0): Apple Podcasts
/// shortcuts, Overcast, Pocket Casts, AntennaPod, Castro, gPodder and hand-made files. Lenient
/// in the ways those files are sloppy: a byte-order mark, HTML entities in titles, bare
/// ampersands in addresses, folders inside folders, no `type`, the same feed twice.
public enum OPMLParser {
    public static func parse(_ data: Data) throws -> OPMLDocument {
        let data = normalised(data)
        var (document, complete) = try parseOnce(data)
        // The usual breakage: a bare "&" in an address, an HTML entity in a title.
        if !complete, let repaired = repairEntities(data), repaired != data,
           case let (second?, secondComplete)? = try? parseOnce(repaired),
           secondComplete || second.feeds.count > (document?.feeds.count ?? 0) {
            (document, complete) = (second, secondComplete)
        }
        // An export cut off at the end still lists the feeds read so far.
        guard let document else { throw OPMLError.malformed }
        guard !document.feeds.isEmpty else { throw complete ? OPMLError.noFeeds : OPMLError.malformed }
        return document
    }

    /// The document as far as it could be read, and whether that was all of it.
    private static func parseOnce(_ data: Data) throws -> (OPMLDocument?, Bool) {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let ok = parser.parse()
        if delegate.rejectedRoot { throw OPMLError.notOPML }
        guard delegate.isOPML else {
            if ok { throw OPMLError.notOPML }
            return (nil, false)
        }
        let title = delegate.title.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        return (OPMLDocument(title: title, feeds: delegate.feeds), ok)
    }

    /// UTF-8 without a byte-order mark or anything before the first `<`; UTF-16 files (some
    /// Windows tools write them) become UTF-8 with the declaration to match.
    static func normalised(_ data: Data) -> Data {
        var text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
            text = text?.replacingOccurrences(of: "encoding=[\"']utf-16[\"']", with: "encoding=\"UTF-8\"", options: [.regularExpression, .caseInsensitive])
        } else if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            text = String(data: data.dropFirst(3), encoding: .utf8)
        }
        guard var text = text ?? (data.first == UInt8(ascii: "<") ? nil : String(data: data, encoding: .utf8)) else { return data }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        if let start = text.firstIndex(of: "<") { text = String(text[start...]) }
        return Data(text.utf8)
    }

    /// Bare ampersands become `&amp;`; HTML's named entities, which XML doesn't know, become the
    /// characters they stand for (or stay as text when unknown).
    static func repairEntities(_ data: Data) -> Data? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let pattern = try! NSRegularExpression(pattern: "&(#[0-9]{1,7};|#[xX][0-9A-Fa-f]{1,6};|([A-Za-z][A-Za-z0-9]{1,8});)?")
        var out = ""
        var last = text.startIndex
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            out += text[last..<range.lowerBound]
            last = range.upperBound
            if match.range(at: 1).location == NSNotFound {
                out += "&amp;"
            } else if let nameRange = Range(match.range(at: 2), in: text) {
                let name = String(text[nameRange])
                if ["amp", "lt", "gt", "quot", "apos"].contains(name) {
                    out += text[range]
                } else {
                    let decoded = HTMLText.decodeEntities("&\(name);")
                    out += decoded == "&\(name);" ? "&amp;\(name);" : decoded.unicodeScalars.map { "&#\($0.value);" }.joined()
                }
            } else {
                out += text[range]
            }
        }
        out += text[last...]
        return Data(out.utf8)
    }

    /// Titles come with stray whitespace and, now and then, entities encoded twice.
    static func clean(_ text: String) -> String {
        HTMLText.decodeEntities(text)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An address as a file has it: trimmed, `feed:`/`podcast:` links turned into `https`, no
    /// scheme taken as `https`. Nil for anything that isn't an http(s) address.
    public static func feedURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        for scheme in ["feed:", "podcast:", "pcast:", "itpc:"] where lower.hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
            while text.hasPrefix("/") { text.removeFirst() }
            if !text.lowercased().hasPrefix("http:") && !text.lowercased().hasPrefix("https:") { text = "https://" + text }
            break
        }
        if !text.contains("://") {
            // Another scheme (mailto:, javascript:) is not a feed; "host:8080/rss" is.
            if text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:(?![0-9])", options: .regularExpression) != nil { return nil }
            text = "https://" + text
        }
        text = text.replacingOccurrences(of: " ", with: "%20")
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// The same feed whatever the spelling: http or https, the host's case, a trailing slash,
    /// a `www.`. For telling whether a show is already followed, never for fetching.
    public static func matchKey(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString.lowercased() }
        components.scheme = nil
        var host = components.host?.lowercased() ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        components.host = host
        if components.port == 80 || components.port == 443 { components.port = nil }
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path
        components.fragment = nil
        return components.string ?? url.absoluteString.lowercased()
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var isOPML = false
        var rejectedRoot = false
        var sawElement = false
        var title: String?
        var feeds: [OPMLFeed] = []
        private var seen: Set<String> = []
        private var depth = 0
        private var inHead = false
        private var inTitle = false
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let name = localName(elementName)
            depth += 1
            if !sawElement {
                sawElement = true
                guard name == "opml" else {
                    rejectedRoot = true
                    parser.abortParsing()
                    return
                }
                isOPML = true
                return
            }
            switch name {
            case "head": inHead = true
            case "title" where inHead: inTitle = true; text = ""
            case "outline": outline(attributes)
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            depth -= 1
            switch localName(elementName) {
            case "head": inHead = false
            case "title" where inTitle: inTitle = false; title = text
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTitle { text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if inTitle { text += String(data: CDATABlock, encoding: .utf8) ?? "" }
        }

        private func localName(_ name: String) -> String {
            (name.split(separator: ":").last.map(String.init) ?? name).lowercased()
        }

        /// A feed is an outline with an `xmlUrl` (in whatever case), or a `url` when it says it
        /// is RSS. Anything else — folders, episodes (Overcast lists them inside each show),
        /// links to web pages — is passed over; folders are read through by the parser itself.
        private func outline(_ attributes: [String: String]) {
            var lower: [String: String] = [:]
            for (key, value) in attributes { lower[key.lowercased()] = value }
            let type = lower["type"]?.trimmingCharacters(in: .whitespaces).lowercased()
            let raw = lower["xmlurl"] ?? (type == "rss" ? lower["url"] : nil)
            guard let raw, let url = OPMLParser.feedURL(raw) else { return }
            guard seen.insert(OPMLParser.matchKey(url)).inserted else { return }
            // gPodder puts the show's description in `text` and its name in `title`.
            let name = [lower["title"], lower["text"]].compactMap { $0.map(OPMLParser.clean) }.first { !$0.isEmpty }
            let website = lower["htmlurl"].flatMap(OPMLParser.feedURL)
            feeds.append(OPMLFeed(title: name ?? url.host() ?? url.absoluteString, feedURL: url, websiteURL: website))
        }
    }
}

/// Writes OPML 2.0 that other podcast apps import: one `rss` outline per show.
public enum OPMLWriter {
    public static func write(title: String, feeds: [OPMLFeed], created: Date = Date()) -> Data {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>\(escape(title))</title>
            <dateCreated>\(rfc822(created))</dateCreated>
          </head>
          <body>

        """
        for feed in feeds {
            xml += "    <outline type=\"rss\" text=\"\(escape(feed.title))\" title=\"\(escape(feed.title))\" xmlUrl=\"\(escape(feed.feedURL.absoluteString))\""
            if let site = feed.websiteURL { xml += " htmlUrl=\"\(escape(site.absoluteString))\"" }
            xml += "/>\n"
        }
        xml += "  </body>\n</opml>\n"
        return Data(xml.utf8)
    }

    /// For an attribute or text: the five XML specials, line breaks kept as references, and
    /// control characters XML 1.0 forbids dropped.
    static func escape(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            case "\n": out += "&#10;"
            case "\r": out += "&#13;"
            case "\t": out += "&#9;"
            default:
                if scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func rfc822(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }
}
