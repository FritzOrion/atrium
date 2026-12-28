import Core
import Foundation

/// The sync service, as this device reaches it. Tests put themselves in between, or in its place.
struct SyncService: Sendable {
    /// Sends JSON to a path, such as `v1/sync`, and gives back what the service answered.
    let post: @Sendable (_ path: String, _ body: Data) async throws(SyncProblem) -> Data
}

extension SyncService {
    /// The service at `url`, over HTTPS.
    init(url: URL) {
        post = { path, body async throws(SyncProblem) in
            var request = URLRequest(url: url.appending(path: path))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await Self.session.data(for: request)
            } catch {
                Log.sync.notice("Can't reach the sync service: \((error as NSError).code, privacy: .public)")
                throw .cantConnect
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                Log.sync.error("The sync service answered with \(status, privacy: .public)")
                throw status >= 500 ? .cantConnect : .failed
            }
            return data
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
