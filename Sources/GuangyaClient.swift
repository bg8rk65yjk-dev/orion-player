import Foundation
import CryptoKit

enum GuangyaError: LocalizedError {
    case message(String)
    case network

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .network: return "连不上光鸭服务器"
        }
    }
}

struct GuangyaSMSSession {
    let verificationID: String
    let captchaToken: String
}

struct GuangyaTokens {
    let accessToken: String
    let refreshToken: String
}

final class GuangyaClient {
    private let accountBase = "https://account.guangyapan.com"
    private let apiBase = "https://api.guangyapan.com"
    private let clientID = "aMe-8VSlkrbQXpUR"
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private var accessToken: String
    private var refreshToken: String
    private var captchaToken: String = ""
    private let deviceID: String
    private let did: String

    var onTokenUpdate: ((String, String) -> Void)?

    init(source: MediaSource) {
        accessToken = source.accessToken ?? ""
        refreshToken = source.refreshToken ?? ""
        deviceID = GuangyaClient.makeDeviceID(seed: source.id)
        did = GuangyaClient.makeDeviceID(seed: source.id + "-did")
    }

    static func makeDeviceID(seed: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(seed.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func randomHex(_ count: Int) -> String {
        (0..<count).map { _ in String(format: "%02x", Int.random(in: 0...255)) }.joined()
    }

    private func baseHeaders(account: Bool) -> [String: String] {
        var headers: [String: String] = [
            "accept": account ? "*/*" : "application/json, text/plain, */*",
            "origin": "https://www.guangyapan.com",
            "referer": "https://www.guangyapan.com/",
            "user-agent": userAgent,
            "x-client-id": clientID,
            "x-client-version": "0.0.1",
            "x-device-id": deviceID,
            "x-device-model": "chrome%2F147.0.0.0",
            "x-device-name": "PC-Chrome",
            "x-device-sign": "wdi10.\(deviceID)\(randomHex(16))",
            "x-net-work-type": "NONE",
            "x-os-version": "MacIntel",
            "x-platform-version": "1",
            "x-protocol-version": "301",
            "x-provider-name": "NONE",
            "x-sdk-version": "9.0.2"
        ]
        if !account, !accessToken.isEmpty {
            headers["authorization"] = "Bearer \(accessToken)"
            headers["did"] = did
            headers["dt"] = "4"
        }
        return headers
    }

    private func fetchValue(_ json: [String: Any], _ key: String) -> Any? {
        if let value = json[key] { return value }
        if let data = json["data"] as? [String: Any], let value = data[key] { return value }
        return nil
    }

    private func errorText(_ json: [String: Any], status: Int) -> String {
        let keys = ["error_description", "error", "msg", "message", "detail"]
        for key in keys {
            if let text = json[key] as? String, !text.isEmpty { return text }
            if let data = json["data"] as? [String: Any], let text = data[key] as? String, !text.isEmpty { return text }
        }
        if let code = json["code"] as? Int, code != 0, code != 200 { return "错误码 \(code)" }
        let raw = String(describing: json)
        return "HTTP \(status)：\(raw.prefix(220))"
    }

    private func post(
        url: String,
        body: [String: Any],
        account: Bool,
        extraHeaders: [String: String] = [:],
        allowRefresh: Bool = true
    ) async throws -> [String: Any] {
        guard let target = URL(string: url) else { throw GuangyaError.network }
        var request = URLRequest(url: target)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("00-\(randomHex(16))-\(randomHex(8))-01", forHTTPHeaderField: "traceparent")
        for (key, value) in baseHeaders(account: account) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GuangyaError.network }

        if http.statusCode == 401, allowRefresh, !refreshToken.isEmpty, account == false {
            try await refresh()
            return try await post(url: url, body: body, account: account, extraHeaders: extraHeaders, allowRefresh: false)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GuangyaError.message("光鸭返回了无法解析的内容（HTTP \(http.statusCode)）")
        }

        if http.statusCode == 401 {
            throw GuangyaError.message("登录已失效，请重新用验证码登录")
        }
        if !(200...299).contains(http.statusCode) {
            throw GuangyaError.message(errorText(json, status: http.statusCode))
        }
        return json
    }

    // MARK: - 登录

    func sendCode(phone: String) async throws -> GuangyaSMSSession {
        var initHeaders: [String: String] = [:]
        if !captchaToken.isEmpty { initHeaders["X-Captcha-Token"] = captchaToken }

        var initBody: [String: Any] = [
            "client_id": clientID,
            "action": "POST:/v1/auth/verification",
            "device_id": deviceID,
            "meta": [
                "username": phone,
                "phone_number": phone,
                "VERIFICATION_PHONE": phone
            ]
        ]
        if !captchaToken.isEmpty { initBody["captcha_token"] = captchaToken }

        let initJSON = try await post(
            url: "\(accountBase)/v1/shield/captcha/init",
            body: initBody,
            account: true,
            extraHeaders: initHeaders
        )

        guard let captcha = fetchValue(initJSON, "captcha_token") as? String, !captcha.isEmpty else {
            throw GuangyaError.message("获取验证码通道失败：\(errorText(initJSON, status: 200))")
        }
        captchaToken = captcha

        let sendJSON = try await post(
            url: "\(accountBase)/v1/auth/verification",
            body: ["phone_number": phone, "target": "ANY", "client_id": clientID],
            account: true,
            extraHeaders: ["X-Captcha-Token": captcha]
        )
        guard let verificationID = fetchValue(sendJSON, "verification_id") as? String, !verificationID.isEmpty else {
            throw GuangyaError.message("发送验证码失败：\(errorText(sendJSON, status: 200))")
        }
        return GuangyaSMSSession(verificationID: verificationID, captchaToken: captcha)
    }

    func signIn(phone: String, code: String, session: GuangyaSMSSession) async throws -> GuangyaTokens {
        let verifyJSON = try await post(
            url: "\(accountBase)/v1/auth/verification/verify",
            body: [
                "verification_id": session.verificationID,
                "verification_code": code,
                "client_id": clientID
            ],
            account: true
        )
        guard let verificationToken = fetchValue(verifyJSON, "verification_token") as? String, !verificationToken.isEmpty else {
            throw GuangyaError.message("验证码校验失败：\(errorText(verifyJSON, status: 200))")
        }

        var signHeaders: [String: String] = [:]
        if !session.captchaToken.isEmpty { signHeaders["X-Captcha-Token"] = session.captchaToken }

        let signJSON = try await post(
            url: "\(accountBase)/v1/auth/signin",
            body: [
                "verification_code": code,
                "verification_token": verificationToken,
                "username": phone,
                "client_id": clientID
            ],
            account: true,
            extraHeaders: signHeaders
        )
        guard let access = fetchValue(signJSON, "access_token") as? String, !access.isEmpty else {
            throw GuangyaError.message("登录失败：\(errorText(signJSON, status: 200))")
        }
        let refresh = (fetchValue(signJSON, "refresh_token") as? String) ?? refreshToken
        accessToken = access
        refreshToken = refresh
        onTokenUpdate?(access, refresh)
        return GuangyaTokens(accessToken: access, refreshToken: refresh)
    }

    func refresh() async throws {
        guard !refreshToken.isEmpty else { throw GuangyaError.message("登录已失效，请重新登录") }
        let json = try await post(
            url: "\(accountBase)/v1/auth/token",
            body: [
                "client_id": clientID,
                "grant_type": "refresh_token",
                "refresh_token": refreshToken
            ],
            account: true,
            extraHeaders: ["x-action": "401"],
            allowRefresh: false
        )
        guard let access = fetchValue(json, "access_token") as? String, !access.isEmpty else {
            throw GuangyaError.message("刷新登录状态失败")
        }
        accessToken = access
        if let next = fetchValue(json, "refresh_token") as? String { refreshToken = next }
        onTokenUpdate?(accessToken, refreshToken)
    }

    // MARK: - 文件

    struct Entry {
        let fileID: String
        let name: String
        let isFolder: Bool
        let size: Int64?
    }

    func list(parentID: String) async throws -> [Entry] {
        var results: [Entry] = []
        var page = 0
        while page < 30 {
            let json = try await post(
                url: "\(apiBase)/userres/v1/file/get_file_list",
                body: [
                    "parentId": parentID,
                    "page": page,
                    "pageSize": 100,
                    "orderBy": 0,
                    "sortType": 0
                ],
                account: false
            )

            let payload: [String: Any]
            if let data = json["data"] as? [String: Any] { payload = data } else { payload = json }

            guard let list = payload["list"] as? [[String: Any]] else {
                throw GuangyaError.message("读取目录失败：\(errorText(json, status: 200))")
            }
            for item in list {
                guard let id = item["fileId"] as? String,
                      let name = item["fileName"] as? String else { continue }
                let resType = item["resType"] as? Int ?? 1
                let size = (item["fileSize"] as? NSNumber)?.int64Value
                results.append(Entry(fileID: id, name: name, isFolder: resType == 2, size: size))
            }
            let total = (payload["total"] as? NSNumber)?.intValue ?? results.count
            if list.count < 100 || results.count >= total { break }
            page += 1
        }
        return results
    }

    func downloadURL(fileID: String) async throws -> URL {
        let json = try await post(
            url: "\(apiBase)/nd.bizuserres.s/v1/get_res_download_url",
            body: ["fileId": fileID],
            account: false
        )
        let payload = (json["data"] as? [String: Any]) ?? json
        let candidates = ["signedURL", "signedUrl", "downloadUrl", "downloadURL", "url"]
        for key in candidates {
            if let text = payload[key] as? String, let url = URL(string: text), !text.isEmpty {
                return url
            }
        }
        throw GuangyaError.message("光鸭没有返回可播放的直链：\(errorText(json, status: 200))")
    }
}
