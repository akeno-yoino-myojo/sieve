import Foundation
import Network

public struct BlockPageContext {
    public let ruleId: UUID?
    public let ruleName: String
    public let rulePattern: String
    public let blockedURL: String
    public let reasonText: String
    public let nextAvailableText: String

    public init(
        ruleId: UUID?,
        ruleName: String,
        rulePattern: String,
        blockedURL: String,
        reasonText: String,
        nextAvailableText: String
    ) {
        self.ruleId = ruleId
        self.ruleName = ruleName
        self.rulePattern = rulePattern
        self.blockedURL = blockedURL
        self.reasonText = reasonText
        self.nextAvailableText = nextAvailableText
    }
}

public struct UnlockAPIRequest: Decodable {
    public let token: String
    public let ruleId: String?
    public let duration: String
    public let scope: String?
    public let password: String
    public let url: String?
}

public enum UnlockAPIResult {
    case success(redirectURL: String)
    case unauthorized(message: String)
    case forbidden(message: String)
    case badRequest(message: String)
}

public final class LocalBlockServer {
    public private(set) var actualPort: UInt16
    public let csrfToken: String

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "io.github.akeno-yoino-myojo.sieve.httpserver", qos: .userInitiated)
    private let templateHTML: String

    public var contextProvider: ((_ ruleId: UUID?, _ blockedURL: String) -> BlockPageContext)?
    public var unlockHandler: ((_ request: UnlockAPIRequest) -> UnlockAPIResult)?

    public init(
        preferredPort: UInt16 = AppConfig.defaultLocalServerPort,
        csrfToken: String = PasswordService.generateRandomHexToken(byteCount: 32)
    ) {
        self.actualPort = preferredPort
        self.csrfToken = csrfToken
        self.templateHTML = Self.loadTemplateHTML()
    }

    deinit {
        stop()
    }

    public func start(completion: ((UInt16) -> Void)? = nil) {
        stop()
        startListener(on: actualPort, allowFallback: true, completion: completion)
    }

    private func startListener(on port: UInt16, allowFallback: Bool, completion: ((UInt16) -> Void)?) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            if allowFallback {
                startListener(on: 0, allowFallback: false, completion: completion)
            }
            return
        }
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let assigned = newListener.port?.rawValue, assigned > 0 {
                        self.actualPort = assigned
                    }
                    completion?(self.actualPort)
                case .failed:
                    if allowFallback {
                        newListener.cancel()
                        self.startListener(on: 0, allowFallback: false, completion: completion)
                    }
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            self.listener = newListener
            newListener.start(queue: queue)
        } catch {
            if allowFallback {
                startListener(on: 0, allowFallback: false, completion: completion)
            }
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    public func blockURL(ruleId: UUID, originalURL: String) -> String {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(actualPort)
        components.path = "/blocked"
        components.queryItems = [
            URLQueryItem(name: "rule", value: ruleId.uuidString),
            URLQueryItem(name: "url", value: originalURL),
            URLQueryItem(name: "token", value: csrfToken)
        ]
        return components.string ?? "http://127.0.0.1:\(actualPort)/blocked?rule=\(ruleId.uuidString)&token=\(csrfToken)"
    }

    public func isBlockServerURL(_ urlString: String) -> Bool {
        guard let components = URLComponents(string: urlString),
              let host = components.host?.lowercased() else {
            return false
        }
        guard host == "127.0.0.1" || host == "localhost" else { return false }
        let port = components.port ?? 80
        return port == Int(actualPort) && components.path == "/blocked"
    }

    // MARK: - HTTP Rendering (Testable)

    public func renderBlockPageHTML(context: BlockPageContext) -> String {
        let replacements: [String: String] = [
            "{{REASON}}": Self.htmlEscape(context.reasonText),
            "{{RULE_NAME}}": Self.htmlEscape(context.ruleName),
            "{{DISPLAY_URL}}": Self.htmlEscape(context.blockedURL),
            "{{RULE_PATTERN}}": Self.htmlEscape(context.rulePattern),
            "{{NEXT_AVAILABLE}}": Self.htmlEscape(context.nextAvailableText),
            "{{CSRF_TOKEN}}": Self.htmlEscape(csrfToken),
            "{{RULE_ID}}": Self.htmlEscape(context.ruleId?.uuidString ?? ""),
            "{{TARGET_URL_ATTR}}": Self.htmlEscape(context.blockedURL)
        ]
        var html = templateHTML
        for (key, value) in replacements {
            html = html.replacingOccurrences(of: key, with: value)
        }
        return html
    }

    public func validateHostHeader(_ hostHeader: String?) -> Bool {
        guard let host = hostHeader?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return host == "127.0.0.1:\(actualPort)" || host == "localhost:\(actualPort)" || host == "127.0.0.1"
    }

    public func handleUnlockPayload(_ bodyData: Data, headerCSRF: String?) -> (statusCode: Int, jsonBody: String) {
        guard let req = try? JSONDecoder().decode(UnlockAPIRequest.self, from: bodyData) else {
            return (400, #"{"ok":false,"error":"リクエスト形式が不正です"}"#)
        }

        let tokenMatchesBody = PasswordService.constantTimeEqual(req.token, csrfToken)
        let tokenMatchesHeader = headerCSRF.map { PasswordService.constantTimeEqual($0, csrfToken) } ?? true
        guard tokenMatchesBody && tokenMatchesHeader else {
            return (403, #"{"ok":false,"error":"CSRFトークンが無効です"}"#)
        }

        guard let handler = unlockHandler else {
            return (500, #"{"ok":false,"error":"解除ハンドラーが未初期化です"}"#)
        }

        switch handler(req) {
        case .success(let redirectURL):
            let payload: [String: Any] = ["ok": true, "redirectUrl": redirectURL]
            let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(#"{"ok":true}"#.utf8)
            return (200, String(data: data, encoding: .utf8) ?? #"{"ok":true}"#)
        case .unauthorized(let msg):
            return (401, Self.errorJSON(msg))
        case .forbidden(let msg):
            return (403, Self.errorJSON(msg))
        case .badRequest(let msg):
            return (400, Self.errorJSON(msg))
        }
    }

    // MARK: - Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let content {
                accumulated.append(content)
            }
            if let request = self.parseCompleteHTTPRequest(accumulated) {
                let response = self.route(request)
                self.sendResponse(response, on: connection)
                return
            }
            if isComplete || error != nil || accumulated.count > 1_048_576 {
                connection.cancel()
                return
            }
            self.receiveHTTPRequest(on: connection, buffer: accumulated)
        }
    }

    private struct HTTPRequest {
        let method: String
        let target: String
        let headers: [String: String]
        let body: Data
    }

    private func parseCompleteHTTPRequest(_ data: Data) -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator) else { return nil }
        let headerData = data[..<headerEnd.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let target = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[name] = value
            }
        }

        let bodyStart = headerEnd.upperBound
        let bodyData = data[bodyStart...]
        if let contentLengthStr = headers["content-length"], let expectedLength = Int(contentLengthStr) {
            guard bodyData.count >= expectedLength else { return nil }
            return HTTPRequest(
                method: method,
                target: target,
                headers: headers,
                body: Data(bodyData.prefix(expectedLength))
            )
        }

        return HTTPRequest(method: method, target: target, headers: headers, body: Data(bodyData))
    }

    private func route(_ request: HTTPRequest) -> Data {
        guard validateHostHeader(request.headers["host"]) else {
            return makeHTTPResponse(
                statusCode: 403,
                reason: "Forbidden",
                contentType: "application/json; charset=utf-8",
                body: Data(#"{"ok":false,"error":"Invalid host"}"#.utf8)
            )
        }

        let components = URLComponents(string: "http://127.0.0.1:\(actualPort)\(request.target)")
        let path = components?.path ?? request.target

        if request.method == "GET" && path == "/health" {
            let body = #"{"ok":true,"app":"Sieve","port":\#(actualPort)}"#
            return makeHTTPResponse(statusCode: 200, reason: "OK", contentType: "application/json; charset=utf-8", body: Data(body.utf8))
        }

        if request.method == "GET" && path == "/blocked" {
            let queryItems = components?.queryItems ?? []
            let ruleIdString = queryItems.first(where: { $0.name == "rule" })?.value
            let ruleId = ruleIdString.flatMap { UUID(uuidString: $0) }
            let blockedURL = queryItems.first(where: { $0.name == "url" })?.value ?? ""

            let context = contextProvider?(ruleId, blockedURL) ?? BlockPageContext(
                ruleId: ruleId,
                ruleName: "アクセス制限",
                rulePattern: "—",
                blockedURL: blockedURL,
                reasonText: "制限中",
                nextAvailableText: "—"
            )

            let html = renderBlockPageHTML(context: context)
            return makeHTTPResponse(
                statusCode: 200,
                reason: "OK",
                contentType: "text/html; charset=utf-8",
                body: Data(html.utf8)
            )
        }

        if request.method == "POST" && path == "/api/unlock" {
            let headerToken = request.headers["x-sieve-csrf"]
            let result = handleUnlockPayload(request.body, headerCSRF: headerToken)
            let reason = result.statusCode == 200 ? "OK" : (result.statusCode == 401 ? "Unauthorized" : "Forbidden")
            return makeHTTPResponse(
                statusCode: result.statusCode,
                reason: reason,
                contentType: "application/json; charset=utf-8",
                body: Data(result.jsonBody.utf8)
            )
        }

        return makeHTTPResponse(
            statusCode: 404,
            reason: "Not Found",
            contentType: "text/plain; charset=utf-8",
            body: Data("Not Found".utf8)
        )
    }

    private func makeHTTPResponse(statusCode: Int, reason: String, contentType: String, body: Data) -> Data {
        let headers = [
            "HTTP/1.1 \(statusCode) \(reason)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var data = Data(headers.utf8)
        data.append(body)
        return data
    }

    private func sendResponse(_ data: Data, on connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    public static func htmlEscape(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func errorJSON(_ message: String) -> String {
        let payload: [String: Any] = ["ok": false, "error": message]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(#"{"ok":false}"#.utf8)
        return String(data: data, encoding: .utf8) ?? #"{"ok":false}"#
    }

    private static func loadTemplateHTML() -> String {
        if let url = Bundle.module.url(forResource: "block_page", withExtension: "html"),
           let html = try? String(contentsOf: url, encoding: .utf8) {
            return html
        }
        if let url = Bundle.main.url(forResource: "block_page", withExtension: "html"),
           let html = try? String(contentsOf: url, encoding: .utf8) {
            return html
        }
        return """
        <!DOCTYPE html><html lang="ja"><head><meta charset="utf-8"><title>Sieve</title></head>
        <body style="font-family:-apple-system,sans-serif;padding:40px;text-align:center;">
        <h1>{{RULE_NAME}}</h1><p>{{REASON}} / {{NEXT_AVAILABLE}}</p><p>{{DISPLAY_URL}}</p>
        </body></html>
        """
    }
}
