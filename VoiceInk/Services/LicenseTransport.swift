import Foundation

protocol LicenseTransport {
    func post(url: URL, body: Data, version: String?) async throws -> (Int, Data)
}

/// Raised only for an ambiguous route on the versioned Polar API. The
/// customer's key has not been judged by a confirmed license endpoint.
enum LicenseRoutingError: Error { case unsupportedVersion }

/// A license key must never follow a redirect, populate a URL cache or appear
/// in a log or error message. Only the initial, fixed HTTPS endpoints are used.
final class PrivateLicenseTransport: NSObject, LicenseTransport, URLSessionTaskDelegate {
    func post(url: URL, body: Data, version: String?) async throws -> (Int, Data) {
        guard url.scheme == "https" else { throw LicenseError.unverified }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(version, forHTTPHeaderField: "Polar-Version")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse, http.url == url, data.count < 256 * 1024 else {
            throw LicenseError.unverified
        }
        if http.statusCode == 429 { throw LicenseError.rateLimited }
        try Self.checkRoute(status: http.statusCode, requested: version,
                            served: http.value(forHTTPHeaderField: "Polar-Version"), data: data)
        return (http.statusCode, data)
    }

    /// Polar also returns 404 when it retires a dated API. A confirmed license
    /// 404 is final. Only a missing route without a matching version echo or
    /// an explicit version error can trigger a single current-version request.
    static func checkRoute(status: Int, requested: String?, served: String?, data: Data) throws {
        guard status == 404, let requested,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let detail = (body["detail"] as? String ?? "").lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let tags = [body["error"], body["type"]].compactMap { ($0 as? String)?.lowercased() }
        let resourceDenied = tags.contains("resourcenotfound") || tags.contains("resource_not_found")
        let routeMissing = !resourceDenied && served != requested && ["not found", "route not found"].contains(detail)
        if routeMissing || detail.contains("api version") || detail.contains("polar-version") {
            throw LicenseRoutingError.unsupportedVersion
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct TrialService: TrialIssuing {
    let publicKey: Data
    var transport: LicenseTransport = PrivateLicenseTransport()

    func request(device: String, nonce: String, priorStart: Int64?) async throws -> TrialReceipt {
        struct Request: Encodable {
            let device, nonce: String
            let prior_start: Int64?
        }
        guard publicKey.count == 32 else { throw LicenseError.unconfigured }
        let body = try JSONEncoder().encode(Request(device: device, nonce: nonce, prior_start: priorStart))
        let (status, data) = try await transport.post(
            url: URL(string: "https://embertype.com/api/v1/trial")!, body: body, version: nil
        )
        guard status == 200 else { throw LicenseError.unavailable }
        return try JSONDecoder().decode(TrialReceipt.self, from: data)
    }
}
