import Foundation

/// A deep link into a module: `atrium://<module>/<path…>?<query>`.
public struct Route: Hashable, Sendable, CustomStringConvertible {
    public static let scheme = "atrium"

    public let module: ModuleID
    /// The path's segments. Empty segments are dropped, since a URL can't keep them apart
    /// (`atrium://x//a` reads as `atrium://x/a`).
    public let path: [String]
    public let query: [String: String]

    public init(_ module: ModuleID, path: [String] = [], query: [String: String] = [:]) {
        self.module = module
        self.path = path.filter { !$0.isEmpty }
        self.query = query
    }

    /// Parses an `atrium://` link. Returns `nil` for other schemes or a missing or invalid module ID.
    public init?(url: URL) {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == Self.scheme,
            let host = components.host?.lowercased(),
            !host.isEmpty
        else { return nil }
        let module = ModuleID(rawValue: host)
        guard module.isValid else { return nil }
        // Split before decoding, so an encoded "/" stays inside its segment.
        let path = components.percentEncodedPath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { $0.removingPercentEncoding ?? String($0) }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        self.init(module, path: path, query: query)
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = module.rawValue
        if !path.isEmpty {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove("/")
            let segments = path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
            components.percentEncodedPath = "/" + segments.joined(separator: "/")
        }
        if !query.isEmpty {
            // URLComponents leaves "&", "=" and "+" alone in query values, which would split or change them.
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&=+")
            func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text }
            components.percentEncodedQueryItems = query.keys.sorted().map { key in
                URLQueryItem(name: encode(key), value: query[key].map(encode))
            }
        }
        guard let url = components.url else {
            preconditionFailure("Route for \(module) can't form a URL")
        }
        return url
    }

    public var description: String { url.absoluteString }
}

/// One request to show a route. Every open makes a new request, so opening the same link twice still
/// reaches the module; a module reacts to each request once with `.task(id: context.request?.id)`.
public struct RouteRequest: Identifiable, Equatable, Sendable {
    /// Where a request came from.
    ///
    /// Only `inApp` requests are the owner's own actions. Text in any other request, such as a
    /// question in a link, came from outside Atrium: show it, but never act on it without the owner's
    /// confirmation (CLAUDE.md, rule 5).
    public enum Origin: Equatable, Sendable {
        /// The owner, inside Atrium: ⌘K, a button, the menu bar or another module.
        case inApp
        /// A link from outside Atrium: another app, a notification or the system.
        case external
        /// A launch argument, for screenshots.
        case launchArgument
    }

    public let id: UUID
    public let route: Route
    public let origin: Origin

    public init(_ route: Route, origin: Origin, id: UUID = UUID()) {
        self.id = id
        self.route = route
        self.origin = origin
    }
}
