import Core
import CryptoKit
import Foundation
import Persistence

/// The way to the sync service. It signs what it's asked to, and reads what comes instead of an answer
/// (`server/sync/README.md`, "Signing a request" and "Errors").
struct ServiceConnection: Sendable {
    /// What came back, whoever sent it.
    struct Reply: Sendable {
        let status: Int
        let body: Data
    }

    /// The service's name, which signatures hold, and to which the owner's passkey belongs.
    let host: String
    let now: @Sendable () -> Date
    /// Sends JSON to a path, with an `Authorization` header if there is one. It throws if nobody answered.
    let send: @Sendable (_ path: String, _ body: Data, _ authorization: String?) async throws(Unreachable) -> Reply

    struct Unreachable: Error {}

    /// How far apart this device's clock and the service's may be. The service also takes a request, or an edit dated ahead,
    /// within that time (`CLOCK_ALLOWANCE` in `server/sync/src/login.ts`, `AHEAD` in `src/sync.ts`).
    static let clockAllowance: TimeInterval = 10 * 60

    /// Asks the service something, as the device whose key signs it, or as nobody.
    func post(_ path: String, _ body: Data, signedWith key: DeviceKey? = nil) async throws(Refusal) -> Data {
        var authorization: String?
        if let key {
            do {
                authorization = try sign(body, for: path, with: key)
            } catch {
                Log.sync.error("This device's key can't sign: \((error as NSError).code, privacy: .public)")
                throw .failed
            }
        }
        let reply: Reply
        do {
            reply = try await send(path, body, authorization)
        } catch {
            throw .cantConnect
        }
        guard reply.status == 200 else {
            let refusal = Refusal(reply, at: now())
            Log.sync.error(
                "The sync service answered with \(reply.status, privacy: .public): \(refusal, privacy: .public)")
            throw refusal
        }
        return reply.body
    }

    private func sign(_ body: Data, for path: String, with key: DeviceKey) throws -> String {
        // The service takes 13 digits. A clock that's so wrong that it needs more or fewer gets the nearest time that has them,
        // and the service then says how wrong it is.
        let milliseconds = min(max((now().timeIntervalSince1970 * 1000).rounded(), 0), 9_999_999_999_999)
        let time = String(format: "%013ld", Int(milliseconds))
        let lines = ["atrium-request-v1", host, "/\(path)", time, SHA256.hash(data: body).hex]
        return "Atrium \(key.id).\(time).\(try key.sign(lines.joined(separator: "\n")))"
    }
}

/// What came instead of an answer from the service. It never holds what the answer said, so it's safe to log.
enum Refusal: Error, Equatable, CustomStringConvertible {
    /// Nobody answered, or the service is down.
    case cantConnect
    /// The owner signed this device out here, or removed it on another one. The reason is `nil` if the service doesn't know it.
    case signedOut(SignedOut?)
    /// The request was signed too far from the service's time. It's positive if this device's clock is ahead.
    case clockWrong(by: TimeInterval)
    /// The setup code is unknown, used or over an hour old.
    case wrongCode
    /// It isn't the owner's passkey.
    case wrongPasskey
    /// There's no passkey yet.
    case notSetUp
    /// The challenge ended before it was signed.
    case tooLate
    /// Either a mistake that the owner can do nothing about, or not the service's words. Someone else can answer in its place,
    /// such as a network that wants a sign-in of its own, and must never sign this device out.
    case failed

    /// Reads what came with a status other than 200, at this time.
    init(_ reply: ServiceConnection.Reply, at now: Date) {
        let said = try? JSONDecoder().decode(Said.self, from: reply.body)
        self =
            switch (reply.status, said?.error) {
            case (401, "signedOut"): .signedOut(said?.removedBy.flatMap { Self.reasons[$0] })
            case (401, "badClock"): said?.now.map { Self.clock(now, against: $0) } ?? .failed
            case (403, "wrongCode"): .wrongCode
            case (403, "wrongPasskey"): .wrongPasskey
            case (409, "notSetUp"): .notSetUp
            case (410, "tooLate"): .tooLate
            case (500..., _): .cantConnect
            default: .failed
            }
    }

    var description: String {
        switch self {
        case .cantConnect: "can't connect"
        case .signedOut: "signed out"
        case .clockWrong(let difference): "the clocks are \(Int(difference)) seconds apart"
        case .wrongCode: "wrong setup code"
        case .wrongPasskey: "wrong passkey"
        case .notSetUp: "not set up"
        case .tooLate: "too late"
        case .failed: "failed"
        }
    }

    /// `removedBy`, as the owner knows it.
    private static let reasons = ["itself": SignedOut.byOwner, "another": .removed]

    /// If the clocks agree, the request was on its way for minutes, such as while the Mac slept. Then another one gets there.
    private static func clock(_ now: Date, against milliseconds: Int) -> Refusal {
        let difference = now.timeIntervalSince(Date(timeIntervalSince1970: Double(milliseconds) / 1000))
        return abs(difference) > ServiceConnection.clockAllowance ? .clockWrong(by: difference) : .cantConnect
    }

    /// The body that comes with an error.
    private struct Said: Decodable {
        let error: String
        /// The service's clock, which it says with `badClock`.
        let now: Int?
        /// Who removed the device, which it says with `signedOut`.
        let removedBy: String?
    }
}

// MARK: - HTTP

extension ServiceConnection {
    /// The owner's service, always over HTTPS.
    init?(host: String) {
        var address = URLComponents()
        (address.scheme, address.host) = ("https", host)
        guard let url = address.url else { return nil }
        self.init(url: url, host: host)
    }

    /// The service at `url`, which calls itself `host`.
    init(url: URL, host: String, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(host: host, now: now) { path, body, authorization async throws(Unreachable) in
            var request = URLRequest(url: url.appending(path: path))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Apple reserves this header for its own sign-ins, but sends one that's set by hand. `SignInCases` would notice if
            // that changed.
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
            request.httpBody = body
            do {
                let (data, response) = try await Self.session.data(for: request)
                return Reply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
            } catch {
                Log.sync.notice("Can't reach the sync service: \((error as NSError).code, privacy: .public)")
                throw Unreachable()
            }
        }
    }

    /// It keeps nothing on the device: no cache, no cookies.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        // It must be well under the 10 minutes that the clocks may be apart, because the service reads its clock before
        // the reply travels.
        configuration.timeoutIntervalForResource = 300
        // The system's own would name the owner's languages, and the versions of Atrium and the system.
        configuration.httpAdditionalHeaders = ["Accept-Language": "en", "User-Agent": "Atrium"]
        return URLSession(configuration: configuration, delegate: RefusesRedirects(), delegateQueue: nil)
    }()
}

/// Sync goes to the owner's own service and nowhere else, so a redirect is an answer like any other, and not 200.
private final class RefusesRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
