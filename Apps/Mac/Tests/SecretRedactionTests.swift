import Foundation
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
        ("https://example.com/done#access_token=abc&state=1", "https://example.com/done#access_token=********&state=1"),
        ("https://example.com/get?access%5Ftoken=abc", "https://example.com/get?access%5Ftoken=********"),
        ("https://keys.example.com/a=b", "https://keys.example.com/a=b"),
        ("https://example.com/go?to=https://b.com/x?token=abc", "https://example.com/go?to=https://b.com/x?token=********"),
        ("https://example.com/go?token=a?key=b&page=2", "https://example.com/go?token=********&page=2"),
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

    /// The value has a normal name, but the text in it has a secret.
    @Test(arguments: [
        (#"{"url":"https:\/\/a.com\/x?access_token=abc&page=2"}"#, #"{"url":"https://a.com/x?access_token=********&page=2"}"#),
        (#"{"data":"{\"user\":\"demo\",\"password\":\"abc\"}"}"#, #"{"data":"{\"user\":\"demo\",\"password\":\"••••••••\"}"}"#),
        (#"{"data":"user=demo&password=abc"}"#, #"{"data":"user=demo&password=********"}"#),
        (#"{"headers":{"Authorization":["Bearer abc", "def"],"Accept":["a"]}}"#, #"{"headers":{"Authorization":["••••••••", "••••••••"],"Accept":["a"]}}"#),
    ])
    func secretsInsideJSONValuesAreMasked(body: String, expected: String) {
        let request = makeRequest(responseBody: Data(body.utf8)).redacted()

        #expect(request.responseBody.map { String(decoding: $0, as: UTF8.self) } == expected)
    }

    @Test(arguments: [
        ("token=abc&page=2&password=hunter2", "token=********&page=2&password=********"),
        (#"<a href="https://a.com/x?token=abc">Go</a>"#, #"<a href="https://a.com/x?token=********">Go</a>"#),
    ])
    func secretsInTextBodiesAreMasked(body: String, expected: String) {
        let request = makeRequest(requestBody: Data(body.utf8)).redacted()

        #expect(request.requestBody.map { String(decoding: $0, as: UTF8.self) } == expected)
    }

    @Test func secretsInOtherHeadersAreMasked() {
        let request = makeRequest(responseHeaders: ["Location": "https://a.com/x?token=abc&page=2"]).redacted()

        #expect(request.responseHeaders == ["Location": "https://a.com/x?token=********&page=2"])
    }

    @Test func secretsInTheErrorTextAreMasked() {
        var request = makeRequest()
        request.error = CapturedError(
            domain: NSURLErrorDomain,
            code: -1001,
            debugDescription: "UserInfo={NSErrorFailingURLKey=https://a.com/x?token=abc, _kCFStreamErrorCodeKey=8}"
        )

        #expect(request.redacted().error?.debugDescription
            == "UserInfo={NSErrorFailingURLKey=https://a.com/x?token=******** _kCFStreamErrorCodeKey=8}")
    }

    @Test(arguments: [
        #"{"type":"token","note":"a \"password\": b","session":{"id":"s1"}}"#,
        #"{"sum":"a = b","formula":"key == value","escaped":"\/ \u00e9"}"#,
        "let key = 1; monkey=2",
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
