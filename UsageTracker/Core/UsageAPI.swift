// Direct download builds only. The App Store build never touches another app's login.
#if DIRECT_BUILD
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum UsageAPIError: Error, Equatable {
    case unauthorized
    case rateLimited(retryAfter: TimeInterval?)
    case http(Int)
    case unreadable
}

enum UsageAPI {
    static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    static func request(token: String) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("UsageTracker/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func fetch(token: String, session: URLSession = .shared) async throws -> Data {
        let (data, response) = try await session.data(for: request(token: token))
        guard let http = response as? HTTPURLResponse else { throw UsageAPIError.unreadable }
        switch http.statusCode {
        case 200:
            return data
        case 401, 403:
            throw UsageAPIError.unauthorized
        case 429:
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0) }
            throw UsageAPIError.rateLimited(retryAfter: retry)
        default:
            throw UsageAPIError.http(http.statusCode)
        }
    }
}
#endif
