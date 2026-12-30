import Foundation
import Testing
@testable import Sieve

@Suite("Local Block Server and Browser Helpers Tests")
struct LocalBlockServerTests {
    @Test("Block page HTML escapes untrusted strings and embeds CSRF token")
    func blockPageEscaping() {
        let server = LocalBlockServer(preferredPort: 48912, csrfToken: "test-csrf-token-123")
        let context = BlockPageContext(
            ruleId: UUID(),
            ruleName: "<script>alert(1)</script>",
            rulePattern: "instagram.com",
            blockedURL: "https://instagram.com/reels/?a=1&b=\"x\"",
            reasonText: "1日上限に到達",
            nextAvailableText: "04:00"
        )
        let html = server.renderBlockPageHTML(context: context)
        #expect(!html.contains("<script>alert(1)</script>"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(html.contains("test-csrf-token-123"))
        #expect(html.contains("04:00"))
    }

    @Test("Unlock API rejects invalid CSRF and accepts valid CSRF")
    func unlockCSRFProtection() {
        let server = LocalBlockServer(preferredPort: 48912, csrfToken: "valid-csrf")
        server.unlockHandler = { req in
            if req.password == "pw123" {
                return .success(redirectURL: req.url ?? "https://instagram.com")
            }
            return .unauthorized(message: "パスワードが違います")
        }

        let badBody = Data(#"{"token":"wrong-csrf","duration":"5m","password":"pw123","url":"https://instagram.com"}"#.utf8)
        let badResp = server.handleUnlockPayload(badBody, headerCSRF: "wrong-csrf")
        #expect(badResp.statusCode == 403)

        let wrongPwBody = Data(#"{"token":"valid-csrf","duration":"5m","password":"nope","url":"https://instagram.com"}"#.utf8)
        let wrongPwResp = server.handleUnlockPayload(wrongPwBody, headerCSRF: "valid-csrf")
        #expect(wrongPwResp.statusCode == 401)

        let okBody = Data(#"{"token":"valid-csrf","duration":"15m","password":"pw123","url":"https://instagram.com"}"#.utf8)
        let okResp = server.handleUnlockPayload(okBody, headerCSRF: "valid-csrf")
        #expect(okResp.statusCode == 200)
        #expect(okResp.jsonBody.contains(#""ok":true"#))
    }

    @Test("AppleScript escaping and block server URL detection")
    func escapingAndURLDetection() {
        let escaped = AppleScriptBridge.escapeAppleScriptString("https://a.com/?q=\"hi\"\\n\n")
        #expect(!escaped.contains("\n"))
        #expect(escaped.contains("\\\"hi\\\""))

        let server = LocalBlockServer(preferredPort: 48912, csrfToken: "tok")
        let blockURL = server.blockURL(ruleId: UUID(), originalURL: "https://instagram.com")
        #expect(server.isBlockServerURL(blockURL))
        #expect(!server.isBlockServerURL("https://instagram.com/direct"))
        #expect(!server.isBlockServerURL("http://127.0.0.1:3000/blocked"))
    }
}
