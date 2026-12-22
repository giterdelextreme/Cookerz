import Foundation

/// Downloads a web page, finds its recipe (`WebRecipeParser`) and its main photo.
public enum WebRecipeImporter {

    /// A recipe ready to save, with its photo when the page had a usable one.
    public struct Result: Sendable {
        public var recipe: Recipe
        public var images: RecipeImages?
    }

    /// Fetches `url` and extracts its recipe. Throws `WebRecipeError` (or a URL error when offline).
    /// A missing or broken photo never fails the import.
    public static func importRecipe(from url: URL, session: URLSession = .shared) async throws -> Result {
        let html = try await fetchPage(url, session: session)
        let found = try WebRecipeParser.parse(html: html, pageURL: url)
        var images: RecipeImages?
        if let imageURL = found.imageURL {
            images = try? await fetchImages(imageURL, session: session)
        }
        return Result(recipe: found.recipe, images: images)
    }

    /// The first http(s) link in `text` (a shared text often contains a title and the link).
    public static func firstWebURL(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme == "http" || url.scheme == "https", url.host() != nil {
            return url
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let matches = detector.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed))
        return matches.lazy.compactMap(\.url).first { $0.scheme == "http" || $0.scheme == "https" }
    }

    // MARK: Network

    /// Some recipe sites refuse requests that don't look like a browser.
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Locale.preferredLanguages.prefix(3).joined(separator: ", "), forHTTPHeaderField: "Accept-Language")
        return request
    }

    static func fetchPage(_ url: URL, session: URLSession) async throws -> String {
        var pageRequest = request(url)
        pageRequest.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: pageRequest)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WebRecipeError.httpStatus(http.statusCode)
        }
        if let mime = response.mimeType?.lowercased(), !mime.hasPrefix("text/"), !mime.contains("html"), !mime.contains("xml") {
            throw WebRecipeError.unreadablePage
        }
        guard let html = decode(data, encodingName: response.textEncodingName) else {
            throw WebRecipeError.unreadablePage
        }
        return html
    }

    /// Uses the charset announced by the server, then UTF-8, then Latin-1 (never fails on bytes).
    static func decode(_ data: Data, encodingName: String?) -> String? {
        if let encodingName {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
                if let text = String(data: data, encoding: encoding) { return text }
            }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func fetchImages(_ url: URL, session: URLSession) async throws -> RecipeImages {
        let (data, response) = try await session.data(for: request(url))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WebRecipeError.httpStatus(http.statusCode)
        }
        return try ImageProcessor.makeImages(from: data)
    }
}
