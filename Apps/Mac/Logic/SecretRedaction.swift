import Foundation

extension CapturedRequest {
    /// The text that replaces a secret header value or a secret JSON string value.
    static let secretMask = "••••••••"
    /// The text that replaces a secret `name=value` value. It is ASCII, so a URL shows it as it is, not percent-encoded.
    static let queryMask = "********"

    /// A copy with the secret values masked, for display and copy.
    ///
    /// A value is secret when its name is secret (`isSecretName`): a header value, a JSON string value, or the value of a
    /// `name=value` pair in the URL, in a header, in a body, or in the error text. A JSON string value can contain a URL
    /// or JSON text, for example when a server sends the request back, so it is searched too.
    /// `Authorization` and `Proxy-Authorization` keep their scheme (`Bearer ••••••••`). All other text stays as sent.
    func redacted() -> CapturedRequest {
        var copy = self
        copy.url = Self.redactedText(url)
        copy.requestHeaders = Self.redactedHeaders(requestHeaders)
        copy.responseHeaders = Self.redactedHeaders(responseHeaders)
        copy.requestBody = requestBody.map(Self.redactedBody)
        copy.responseBody = responseBody.map(Self.redactedBody)
        copy.error?.debugDescription = Self.redactedText(error?.debugDescription ?? "")
        return copy
    }

    /// A copy with only the secret query values masked. Use it where only the URL shows: it does not read the bodies.
    func redactingURL() -> CapturedRequest {
        var copy = self
        copy.url = Self.redactedText(url)
        return copy
    }

    /// True for `authorization` and `proxy-authorization`, and for names that contain `token`, `secret`, `password`,
    /// `key`, `session` or `cookie`, in any case. Some names that are not secret match too, for example `keyboard`.
    static func isSecretName(_ name: String) -> Bool {
        let name = name.lowercased()
        return name == "authorization" || name == "proxy-authorization"
            || ["token", "secret", "password", "key", "session", "cookie"].contains { name.contains($0) }
    }

    private static func redactedHeaders(_ headers: [String: String]) -> [String: String] {
        headers.reduce(into: [:]) { result, header in
            let (name, value) = header
            guard isSecretName(name) else {
                result[name] = redactedText(value)
                return
            }
            let keepsScheme = ["authorization", "proxy-authorization"].contains(name.lowercased())
            if keepsScheme, let space = value.firstIndex(of: " ") {
                result[name] = String(value[..<space]) + " " + secretMask
            } else {
                result[name] = secretMask
            }
        }
    }

    /// The name in a `name=value` pair at the start of a text or after `?`, `&`, or `#`, as in a URL or a form body.
    /// The value is not in the match, because it can contain a URL with its own pairs.
    private static let pairName = try! NSRegularExpression(pattern: #"(?:^|[?&#])([^=&?#/\s"<>]+)="#)
    private static let pairEnd = CharacterSet(charactersIn: "&#\"<>").union(.whitespacesAndNewlines)

    /// `text` with the value of each secret `name=value` pair masked.
    private static func redactedText(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "=")) else { return text }
        let source = text as NSString
        var output = ""
        var copied = 0
        for match in pairName.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let name = source.substring(with: match.range(at: 1))
            let start = NSMaxRange(match.range)
            // `start < copied`: the pair is inside a value that is already masked.
            guard start >= copied, isSecretName(name.removingPercentEncoding ?? name) else { continue }
            output += source.substring(with: NSRange(location: copied, length: start - copied)) + queryMask
            let end = source.rangeOfCharacter(from: pairEnd, range: NSRange(location: start, length: source.length - start))
            copied = end.location == NSNotFound ? source.length : end.location
        }
        return copied == 0 ? text : output + source.substring(from: copied)
    }

    /// `body` with its secret values masked: as JSON, or else as text. Binary data stays as it is.
    private static func redactedBody(_ body: Data) -> Data {
        if let json = redactedJSON(body) { return json }
        guard let text = String(data: body, encoding: .utf8) else { return body }
        return Data(redactedText(text).utf8)
    }

    /// `literal`, a JSON string with its quotes, with the secrets in its text masked. Nil if it has none.
    private static func redactedLiteral(_ literal: ArraySlice<UInt8>) -> Data? {
        // Without one of these, the text has no pair and no JSON object. Most strings stop here.
        guard literal.contains(where: { $0 == UInt8(ascii: "=") || $0 == UInt8(ascii: "{") }),
              let text = try? JSONDecoder().decode(String.self, from: Data(literal)) else { return nil }
        let masked = String(decoding: redactedBody(Data(text.utf8)), as: UTF8.self)
        guard masked != text else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return try? encoder.encode(masked)
    }

    /// `body` with the string value after each secret key, or each string in the list after it, replaced by `"••••••••"`.
    /// Other strings go through `redactedLiteral`. All other bytes stay.
    /// Nil when `body` is not JSON: it does not start with `{` or `[`, or a string does not end.
    private static func redactedJSON(_ body: Data) -> Data? {
        let bytes = [UInt8](body)
        let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
        guard let first = bytes.first(where: { !whitespace.contains($0) }),
              first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else { return nil }
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), colon = UInt8(ascii: ":")
        let mask = Array("\"\(secretMask)\"".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var masksNextString = false
        // In the list after a secret key: `masksNextString` stays true until the list ends.
        var isInSecretList = false
        var didMask = false
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            guard byte == quote else {
                if masksNextString && byte == UInt8(ascii: "[") {
                    isInSecretList = true
                } else if !whitespace.contains(byte) && byte != colon && !(isInSecretList && byte == UInt8(ascii: ",")) {
                    masksNextString = false
                    isInSecretList = false
                }
                output.append(byte)
                index += 1
                continue
            }
            // Find the closing quote. A backslash escapes the next byte.
            var end = index + 1
            while end < bytes.count && bytes[end] != quote {
                end += bytes[end] == backslash ? 2 : 1
            }
            guard end < bytes.count else { return nil }
            end += 1 // After the closing quote.
            var next = end
            while next < bytes.count && whitespace.contains(bytes[next]) { next += 1 }
            if next < bytes.count && bytes[next] == colon {
                // A key: the next string is masked when the key is secret.
                masksNextString = isSecretName(String(decoding: bytes[(index + 1)..<(end - 1)], as: UTF8.self))
                output.append(contentsOf: bytes[index..<end])
            } else if masksNextString {
                output.append(contentsOf: mask)
                masksNextString = isInSecretList
                didMask = true
            } else if let masked = redactedLiteral(bytes[index..<end]) {
                output.append(contentsOf: masked)
                didMask = true
            } else {
                output.append(contentsOf: bytes[index..<end])
            }
            index = end
        }
        return didMask ? Data(output) : body
    }
}
