import Foundation
@testable import NetworkTrailWire
import Testing

struct SecretRedactionTests {
    @Test(arguments: [
        ("Authorization", true),
        ("Proxy-Authorization", true),
        ("X-Auth-Token", true),
        ("client_secret", true),
        ("Password", true),
        ("x-api-key", true),
        ("sessionId", true),
        ("Set-Cookie", true),
        ("Accept", false),
        ("Content-Type", false),
        ("author", false),
    ])
    func secretNames(name: String, isSecret: Bool) {
        #expect(CapturedRequest.isSecretName(name) == isSecret)
    }

    @Test func secretHeaderValuesAreMasked() {
        let request = makeRequest(
            requestHeaders: ["X-Api-Key": "abc123", "Accept": "application/json"],
            responseHeaders: ["Set-Cookie": "id=42; Path=/", "Content-Type": "text/plain"]
        ).redacted()

        #expect(request.requestHeaders == ["X-Api-Key": "••••••••", "Accept": "application/json"])
        #expect(request.responseHeaders == ["Set-Cookie": "••••••••", "Content-Type": "text/plain"])
    }

    @Test(arguments: [
        ("Bearer abc.def.ghi", "Bearer ••••••••"),
        ("abc123", "••••••••"),
    ])
    func authorizationKeepsItsScheme(value: String, expected: String) {
        let request = makeRequest(requestHeaders: ["Authorization": value]).redacted()

        #expect(request.requestHeaders["Authorization"] == expected)
    }

    @Test(arguments: [
        ("https://example.com/get?access_token=abc&page=2#top", "https://example.com/get?access_token=********&page=2#top"),
        ("https://example.com/get?page=2&flag", "https://example.com/get?page=2&flag"),
        ("not a url", "not a url"),
    ])
    func secretQueryValuesAreMasked(url: String, expected: String) {
        #expect(makeRequest(url: url).redacted().url == expected)
    }

    @Test func redactingURLMasksOnlyTheURL() {
        let request = makeRequest(
            url: "https://example.com/get?token=abc",
            requestHeaders: ["Authorization": "Bearer abc"],
            requestBody: Data(#"{"password":"x"}"#.utf8)
        ).redactingURL()

        #expect(request.url == "https://example.com/get?token=********")
        #expect(request.requestHeaders == ["Authorization": "Bearer abc"])
        #expect(request.requestBody == Data(#"{"password":"x"}"#.utf8))
    }

    @Test func secretJSONStringValuesAreMaskedAtAnyDepth() {
        let body = #"{"user":{"name":"Ann","password":"hunter2"},"items":[{"api_key" : "k1"}],"count":3}"#
        let request = makeRequest(requestBody: Data(body.utf8), responseBody: Data(body.utf8)).redacted()

        let expected = #"{"user":{"name":"Ann","password":"••••••••"},"items":[{"api_key" : "••••••••"}],"count":3}"#
        #expect(request.requestBody == Data(expected.utf8))
        #expect(request.responseBody == Data(expected.utf8))
    }

    @Test(arguments: [
        #"{"type":"token","note":"a \"password\": b","session":{"id":"s1"}}"#,
        "token=abc&password=hunter2",
        #"{"token":"not closed}"#,
    ])
    func otherBodiesStayAsSent(body: String) {
        #expect(makeRequest(requestBody: Data(body.utf8)).redacted().requestBody == Data(body.utf8))
    }

    private func makeRequest(
        url: String = "https://example.com/post",
        requestHeaders: [String: String] = [:],
        responseHeaders: [String: String] = [:],
        requestBody: Data? = nil,
        responseBody: Data? = nil
    ) -> CapturedRequest {
        CapturedRequest(
            id: UUID(),
            clientID: "com.example.Demo|SIM-A",
            clientLaunchedAt: Date(),
            createdAt: Date(),
            method: "POST",
            url: url,
            statusCode: 200,
            duration: nil,
            requestHeaders: requestHeaders,
            responseHeaders: responseHeaders,
            requestBody: requestBody,
            responseBody: responseBody,
            error: nil,
            isComplete: true
        )
    }
}
