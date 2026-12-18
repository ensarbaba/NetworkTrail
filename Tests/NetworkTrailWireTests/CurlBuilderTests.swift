import Foundation
@testable import NetworkTrailWire
import Testing

struct CurlBuilderTests {
    @Test func textBodyThatStartsWithAtIsRawData() {
        // `-d @file` makes curl read a file.
        let command = CurlBuilder.make(from: request(body: Data("@/etc/passwd".utf8)))

        #expect(command.hasSuffix("--data-raw '@/etc/passwd'"))
        #expect(!command.contains(" -d "))
    }

    @Test func binaryBodyIsDecodedByTheShell() {
        let command = CurlBuilder.make(from: request(body: Data([0xFF, 0x00, 0xFE])))

        #expect(command.hasSuffix("--data-binary @<(echo '/wD+' | base64 --decode)"))
    }

    @Test func singleQuoteInAValueIsEscaped() {
        var request = request(body: nil)
        request.requestHeaders = ["X-Name": "O'Brien"]

        #expect(CurlBuilder.make(from: request) == #"curl -X 'POST' 'https://example.com/upload' -H 'X-Name: O'\''Brien'"#)
    }

    private func request(body: Data?) -> CapturedRequest {
        CapturedRequest(
            id: UUID(), clientID: "com.example.Demo|SIM-A", clientLaunchedAt: Date(), createdAt: Date(),
            method: "POST", url: "https://example.com/upload", statusCode: nil, duration: nil,
            requestHeaders: [:], responseHeaders: [:], requestBody: body, responseBody: nil,
            error: nil, isComplete: false
        )
    }
}
