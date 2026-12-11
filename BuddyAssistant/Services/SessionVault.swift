import Foundation
import WebKit

/// 会话保险库: 每个账号的登录凭据 (Bearer Token / Cookie) 按账号 ID 存放在 Keychain 中。
/// - Token: 网页登录后自动从 localStorage 捕获, 或用户手动粘贴
/// - Cookie: 网页登录后从 WKWebView 收割
/// 不同账号的凭据物理隔离, 切换账号时恢复对应 WebView 会话。
@MainActor
final class SessionVault {
    static let shared = SessionVault()
    private init() {}

    enum VaultError: LocalizedError {
        case nothingCaptured
        var errorDescription: String? {
            "未在网页会话中捕获到任何登录凭据 (Token/Cookie)。请确认已完成登录, 或改用手动粘贴 Token。"
        }
    }

    // MARK: - Keychain 键

    private func tokenKey(_ id: UUID) -> String { "token.\(id.uuidString)" }
    private func cookieKey(_ id: UUID) -> String { "cookies.\(id.uuidString)" }
    private func userIdKey(_ id: UUID) -> String { "uid.\(id.uuidString)" }

    // MARK: - Token

    func saveToken(_ token: String, for accountId: UUID) throws {
        try KeychainService.save(Data(token.utf8), account: tokenKey(accountId))
    }

    func bearerToken(for accountId: UUID) -> String? {
        guard let data = KeychainService.load(account: tokenKey(accountId)) else { return nil }
        let token = String(data: data, encoding: .utf8)
        return (token?.isEmpty == false) ? token : nil
    }

    // MARK: - 用户 ID (X-User-Id 请求头必需)

    func saveUserId(_ uid: String, for accountId: UUID) throws {
        try KeychainService.save(Data(uid.utf8), account: userIdKey(accountId))
    }

    func userId(for accountId: UUID) -> String? {
        guard let data = KeychainService.load(account: userIdKey(accountId)) else { return nil }
        let uid = String(data: data, encoding: .utf8)
        return (uid?.isEmpty == false) ? uid : nil
    }

    func hasCredential(for accountId: UUID) -> Bool {
        bearerToken(for: accountId) != nil || !cookies(for: accountId).isEmpty
    }

    // MARK: - Cookie

    func saveCookies(_ cookies: [HTTPCookie], for accountId: UUID) throws {
        guard !cookies.isEmpty else { return }
        let props = cookies.map { $0.properties }
        let data = try PropertyListSerialization.data(fromPropertyList: props, format: .binary, options: 0)
        try KeychainService.save(data, account: cookieKey(accountId))
    }

    func cookies(for accountId: UUID) -> [HTTPCookie] {
        guard let data = KeychainService.load(account: cookieKey(accountId)),
              let raw = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        else { return [] }
        return raw.compactMap { props in
            var dict: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in props { dict[HTTPCookiePropertyKey(k)] = v }
            return HTTPCookie(properties: dict)
        }
    }

    func cookieHeader(for accountId: UUID) -> String? {
        let cookies = cookies(for: accountId)
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    func deleteAll(for accountId: UUID) {
        KeychainService.delete(account: tokenKey(accountId))
        KeychainService.delete(account: cookieKey(accountId))
        KeychainService.delete(account: userIdKey(accountId))
    }

    // MARK: - 认证模式 (验证通过的凭据类型)

    func saveAuthMode(_ mode: String, for accountId: UUID) {
        if let data = mode.data(using: .utf8) {
            try? KeychainService.save(data, account: "authmode.\(accountId.uuidString)")
        }
    }

    func authMode(for accountId: UUID) -> String {
        guard let data = KeychainService.load(account: "authmode.\(accountId.uuidString)") else { return "both" }
        return String(data: data, encoding: .utf8) ?? "both"
    }

    // MARK: - 保存验证通过的凭据

    func saveCredential(token: String?, cookies: [HTTPCookie], authMode: String,
                        userId: String? = nil, for accountId: UUID) throws {
        if let token { try saveToken(token, for: accountId) }
        if !cookies.isEmpty { try saveCookies(cookies, for: accountId) }
        if let userId { try saveUserId(userId, for: accountId) }
        saveAuthMode(authMode, for: accountId)
    }

    // MARK: - 网页登录提取 (提取与保存分离: 提取后先验证, 通过才保存)

    /// 从当前页面 localStorage 提取 accessToken (JWT) 与用户 uid, 不保存。
    /// 签到接口鉴权需要两个请求头: Authorization: Bearer <token> + X-User-Id: <uid>
    func harvestCredentialsFromCurrentPage() async -> (token: String?, uid: String?) {
        let js = """
        (function(){
            var out = {};
            for (var i = 0; i < localStorage.length; i++) {
                var k = localStorage.key(i);
                out[k] = localStorage.getItem(k);
            }
            return JSON.stringify(out);
        })()
        """
        guard let raw = await evaluateJS(js),
              let json = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            return (nil, nil)
        }
        return (Self.findToken(in: dict), Self.findUserId(in: dict))
    }

    /// 当前 WebView 全部 Cookie (不保存)
    func currentCookies() async -> [HTTPCookie] {
        await webViewCookies()
    }

    /// 在扁平/嵌套结构里寻找 accessToken: 优先键名匹配, 其次 JWT 形态扫描
    static func findToken(in root: Any) -> String? {
        // 1) 键名匹配
        if let v = JSONExplorer.find(root, names: ["accessToken", "accesstoken", "token", "authToken"]) {
            if let s = JSONExplorer.asString(v), looksLikeToken(s) { return s }
            // token 可能嵌套在对象里
            if let dict = v as? [String: Any],
               let s = JSONExplorer.asString(JSONExplorer.find(dict, names: ["accessToken", "token", "authToken"])),
               looksLikeToken(s) { return s }
        }
        // 2) 扫描所有字符串值中的 JWT
        var jwt: String?
        JSONExplorer.walk(root) { _, value in
            if jwt == nil, let s = value as? String, looksLikeToken(s) { jwt = s }
        }
        return jwt
    }

    static func looksLikeToken(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count < 20 || t.count > 4096 { return false }
        // JWT 形态: header.payload.signature
        let parts = t.split(separator: ".")
        return parts.count == 3 && t.hasPrefix("eyJ")
    }

    /// 在扁平/嵌套结构里寻找用户 uid (X-User-Id 请求头的值)。
    /// 键名匹配 uid/userId/user_id 等变体; 值为数字或短字符串。
    static func findUserId(in root: Any) -> String? {
        let keyNames = ["uid", "userId", "user_id", "userid", "userUID", "user_uid"]
        var found: String?
        JSONExplorer.walk(root) { key, value in
            guard found == nil, let key else { return }
            let k = key.lowercased()
            guard keyNames.contains(where: { $0.lowercased() == k }) else { return }
            if let s = JSONExplorer.asString(value), !s.isEmpty, s.count <= 128 { found = s }
            else if let n = value as? Int { found = String(n) }
            else if let n = value as? Double { found = String(Int(n)) }
        }
        return found
    }

    // MARK: - WebView 会话恢复 (账号切换)

    func restoreWebViewSession(for accountId: UUID) async {
        let savedCookies = cookies(for: accountId)
        await clearWebViewCookies()
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in savedCookies {
            await setCookie(cookie, in: store)
        }
    }

    func clearWebViewCookies() async {
        let current = await webViewCookies()
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in current {
            await deleteCookie(cookie, in: store)
        }
    }

    // MARK: - WKWebView Cookie 基础操作

    private func webViewCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { cont in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies {
                cont.resume(returning: $0)
            }
        }
    }

    private func setCookie(_ cookie: HTTPCookie, in store: WKHTTPCookieStore) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.setCookie(cookie) { cont.resume() }
        }
    }

    private func deleteCookie(_ cookie: HTTPCookie, in store: WKHTTPCookieStore) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.delete(cookie) { cont.resume() }
        }
    }

    private func evaluateJS(_ script: String) async -> String? {
        let webView = LoginWebViewHolder.sharedWebView
        guard let result = try? await webView.evaluateJavaScript(script) as? String else { return nil }
        return result
    }
}
