import SnapPinCore
import Foundation

/// 截图、查词 URL 和模型响应不进入共享缓存或 Cookie 存储。
enum PrivateRequestSession {
    static let shared: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()
}

extension PrivateRequestSession {
    static func allows(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return url.scheme?.lowercased() == "https" ||
            (url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host))
    }

    static func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url, allows(url) else {
            throw NSError(domain: "PeekatShot.Transport", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t("Use an HTTPS endpoint. HTTP is allowed only for loopback addresses.", zh: "请使用 HTTPS 服务地址，HTTP 仅支持本机回环地址。")
            ])
        }
        try Task.checkCancellation()
        return try await shared.data(for: request, delegate: NoRedirect())
    }

    // A redirect could forward a provider-specific header or screenshot to another endpoint.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func httpMessage(_ status: Int) -> String {
        switch status {
        case 300..<400: return L10n.t("HTTP \(status). Enter the final endpoint URL. The redirect was blocked.", zh: "HTTP \(status)：请填写服务商最终地址，已阻止重定向。")
        case 401, 403: return L10n.t("HTTP \(status). Check the API key and model permissions.", zh: "HTTP \(status)：请检查密钥及模型权限。")
        case 429: return L10n.t("HTTP 429. Check the provider quota or retry later.", zh: "HTTP 429：请检查配额或稍后重试。")
        default: return L10n.t("HTTP \(status). Check the endpoint and model settings.", zh: "HTTP \(status)：请检查服务地址及模型设置。")
        }
    }
}
