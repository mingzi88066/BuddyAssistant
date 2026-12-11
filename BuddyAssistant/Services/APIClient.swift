import Foundation

/// 独立的 API 会话: 不使用共享 CookieStorage, 不自动附带 Cookie。
/// 每次请求显式携带"指定账号"的 Bearer Token 或 Cookie 头,
/// 从根本上杜绝多账号凭据串用 (Cookie 混用 / 领错账号)。
final class APIClient {
    static let shared = APIClient()

    struct Response {
        let httpStatus: Int
        let data: Data
        var text: String? { String(data: data, encoding: .utf8) }
    }

    enum APIError: LocalizedError {
        case badURL
        case transport(String)

        var errorDescription: String? {
            switch self {
            case .badURL: return "接口地址无效, 请检查设置中的 URL 配置"
            case .transport(let m): return "网络请求失败: \(m)"
            }
        }
    }

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpCookieStorage = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 40
        session = URLSession(configuration: cfg)
    }

    func request(method: String,
                 baseURL: String,
                 path: String,
                 authToken: String?,
                 cookieHeader: String?,
                 userId: String? = nil,
                 extraHeaders: [String: String] = [:],
                 jsonBody: [String: Any]? = nil) async throws -> Response {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleanPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanPath.hasPrefix("/") { cleanPath.removeFirst() }
        if base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, !cleanPath.isEmpty, let url = URL(string: base + "/" + cleanPath) else {
            throw APIError.badURL
        }

        var req = URLRequest(url: url)
        req.httpMethod = method.uppercased()
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if jsonBody != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let authToken, !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        // 社区实测: 签到接口鉴权需要同时携带用户 ID 请求头
        if let userId, !userId.isEmpty {
            req.setValue(userId, forHTTPHeaderField: "X-User-Id")
        }
        if let cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        for (k, v) in extraHeaders where !k.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let jsonBody {
            req.httpBody = try? JSONSerialization.data(withJSONObject: jsonBody)
        }

        do {
            let (data, urlResp) = try await session.data(for: req)
            let http = urlResp as? HTTPURLResponse
            return Response(httpStatus: http?.statusCode ?? 0, data: data)
        } catch let e as URLError {
            throw APIError.transport(e.localizedDescription)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }
}
