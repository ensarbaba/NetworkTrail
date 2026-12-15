import Foundation

extension CapturedRequest {
    /// The text that replaces a secret header value or a secret JSON string value.
    public static let secretMask = "••••••••"
    /// The text that replaces a secret query value. It is ASCII, so the URL shows it as it is, not percent-encoded.
    static let queryMask = "********"

    /// A copy with the secret values masked, for display and copy.
    ///
    /// A value is secret when its name is secret (`isSecretName`): a header value, a query value, or a JSON string value
    /// in the request or response body. `Authorization` and `Proxy-Authorization` keep their scheme (`Bearer ••••••••`).
    /// All other text stays as sent. A body that is not a JSON object or array stays as it is.
    public func redacted() -> CapturedRequest {
        var copy = self
        copy.url = Self.redactedURL(url)
        copy.requestHeaders = Self.redactedHeaders(requestHeaders)
        copy.responseHeaders = Self.redactedHeaders(responseHeaders)
        copy.requestBody = requestBody.map(Self.redactedJSON)
        copy.responseBody = responseBody.map(Self.redactedJSON)
        return copy
    }

    /// A copy with only the secret query values masked. Use it where only the URL shows: it does not read the bodies.
    public func redactingURL() -> CapturedRequest {
        var copy = self
        copy.url = Self.redactedURL(url)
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
                result[name] = value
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

    private static func redactedURL(_ url: String) -> String {
        guard var components = URLComponents(string: url),
              let items = components.percentEncodedQueryItems,
              items.contains(where: isSecretQueryItem) else { return url }
        components.percentEncodedQueryItems = items.map { item in
            isSecretQueryItem(item) ? URLQueryItem(name: item.name, value: queryMask) : item
        }
        return components.string ?? url
    }

    private static func isSecretQueryItem(_ item: URLQueryItem) -> Bool {
        item.value != nil && isSecretName(item.name.removingPercentEncoding ?? item.name)
    }

    /// `body` with the string value after each secret key replaced by `"••••••••"`. All other bytes stay.
    /// Returns `body` when it does not start with `{` or `[`, when a string does not end, or when it has no secret key.
    private static func redactedJSON(_ body: Data) -> Data {
        let bytes = [UInt8](body)
        let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
        guard let first = bytes.first(where: { !whitespace.contains($0) }),
              first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else { return body }
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), colon = UInt8(ascii: ":")
        let mask = Array("\"\(secretMask)\"".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var masksNextString = false
        var didMask = false
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            guard byte == quote else {
                if !whitespace.contains(byte) && byte != colon { masksNextString = false }
                output.append(byte)
                index += 1
                continue
            }
            // Find the closing quote. A backslash escapes the next byte.
            var end = index + 1
            while end < bytes.count && bytes[end] != quote {
                end += bytes[end] == backslash ? 2 : 1
            }
            guard end < bytes.count else { return body }
            end += 1 // After the closing quote.
            var next = end
            while next < bytes.count && whitespace.contains(bytes[next]) { next += 1 }
            if next < bytes.count && bytes[next] == colon {
                // A key: the next string is masked when the key is secret.
                masksNextString = isSecretName(String(decoding: bytes[(index + 1)..<(end - 1)], as: UTF8.self))
                output.append(contentsOf: bytes[index..<end])
            } else if masksNextString {
                output.append(contentsOf: mask)
                masksNextString = false
                didMask = true
            } else {
                output.append(contentsOf: bytes[index..<end])
            }
            index = end
        }
        return didMask ? Data(output) : body
    }
}
