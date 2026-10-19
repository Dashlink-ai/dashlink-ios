import Foundation

struct ResolveClient {
    var session: URLSession = .shared
    var retryCount: Int = 1

    func fetch(_ url: URL, apiKey: String, completion: @escaping (Result<[String: String], Error>) -> Void) {
        attempt(url, apiKey: apiKey, remaining: retryCount, completion: completion)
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
                if remaining > 0 {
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
