import Foundation

protocol ResolveFetching {
    func fetch(_ url: URL, apiKey: String, completion: @escaping (Result<[String: String], Error>) -> Void)
}

protocol MissSending {
    func sendMiss(_ url: URL, apiKey: String)
}

/// Outcome classes for the JSON resolve. 2xx with a parseable body is success.
/// A 4xx other than 408 or 429 is permanent. 408, 429, 5xx, timeouts and
/// network errors are retryable.
enum ResolveFailure {
    static func isPermanent(_ error: Error) -> Bool {
        if case DashlinkError.httpStatus(let code) = error {
            return isPermanent(status: code)
        }
        return false
    }

    static func isPermanent(status code: Int) -> Bool {
        (400...499).contains(code) && code != 408 && code != 429
    }
}

struct ResolveClient: ResolveFetching, MissSending {
    var session: URLSession = .shared
    var retryCount: Int = 1

    func fetch(_ url: URL, apiKey: String, completion: @escaping (Result<[String: String], Error>) -> Void) {
        attempt(url, apiKey: apiKey, remaining: retryCount, completion: completion)
    }

    /// One-shot `deferred_miss` report. Fire-and-forget: the 204 is not read and nothing is retried.
    func sendMiss(_ url: URL, apiKey: String) {
        session.dataTask(with: Self.missRequest(url, apiKey: apiKey)) { _, _, _ in }.resume()
    }

    static func missRequest(_ url: URL, apiKey: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("DashlinkiOS/\(DynamicLinks.sdkVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.timeoutInterval = 8
        return request
    }

    private func attempt(_ url: URL, apiKey: String, remaining: Int, completion: @escaping (Result<[String: String], Error>) -> Void) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("DashlinkiOS/\(DynamicLinks.sdkVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.timeoutInterval = 8
        session.dataTask(with: request) { data, response, error in
            if let error {
                if remaining > 0 {
                    attempt(url, apiKey: apiKey, remaining: remaining - 1, completion: completion)
                    return
                }
                completion(.failure(error))
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                if remaining > 0 && !ResolveFailure.isPermanent(status: code) {
                    attempt(url, apiKey: apiKey, remaining: remaining - 1, completion: completion)
                    return
                }
                completion(.failure(DashlinkError.httpStatus(code)))
                return
            }
            guard let data, !data.isEmpty else {
                completion(.failure(DashlinkError.emptyBody))
                return
            }
            do {
                completion(.success(try Self.parse(data)))
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }

    static func parse(_ data: Data) throws -> [String: String] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DashlinkError.decode
        }
        var out: [String: String] = [:]
        for (key, value) in obj {
            out[key] = String(describing: value)
        }
        return out
    }
}
