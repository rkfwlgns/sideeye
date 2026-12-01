import Foundation

/// A model backend. Providers only turn a prompt into text; parsing and validation happen in `LLMVerdict`.
public protocol LLMProvider: Sendable {
    var name: String { get }
    func complete(system: String, user: String) async throws -> String
}

public enum LLMError: Error, LocalizedError {
    case http(status: Int, body: String)
    case emptyResponse
    case badURL

    public var errorDescription: String? {
        switch self {
        case .http(let status, let body): "HTTP \(status): \(body)"
        case .emptyResponse: "The provider returned an empty response."
        case .badURL: "The provider URL is invalid."
        }
    }
}

/// Small JSON-over-HTTPS helper shared by the providers. Never logs headers (they carry API keys).
enum HTTP {
    static func postJSON(_ url: URL, headers: [String: String], body: some Encodable, session: URLSession, timeout: TimeInterval = 60) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let snippet = String(decoding: data.prefix(300), as: UTF8.self)
            throw LLMError.http(status: status, body: snippet)
        }
        return data
    }
}

private struct ChatMessage: Codable {
    var role: String
    var content: String
}

// MARK: - Anthropic

public struct AnthropicProvider: LLMProvider {
    public var name: String { "Anthropic" }
    public var apiKey: String
    public var model: String
    public var endpoint: URL
    var session: URLSession

    public init(apiKey: String, model: String = "claude-haiku-5-5", endpoint: URL = URL(string: "https://api.anthropic.com/v1/messages")!, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.model = model
        self.endpoint = endpoint
        self.session = session
    }

    private struct RequestBody: Encodable {
        var model: String
        var max_tokens: Int
        var system: String
        var messages: [ChatMessage]
    }

    private struct ResponseBody: Decodable {
        struct Block: Decodable { var type: String; var text: String? }
        var content: [Block]
    }

    public func complete(system: String, user: String) async throws -> String {
        let data = try await HTTP.postJSON(
            endpoint,
            headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
            body: RequestBody(model: model, max_tokens: 1024, system: system, messages: [ChatMessage(role: "user", content: user)]),
            session: session)
        let text = try JSONDecoder().decode(ResponseBody.self, from: data).content.compactMap(\.text).joined()
        guard !text.isEmpty else { throw LLMError.emptyResponse }
        return text
    }
}

// MARK: - OpenAI (and OpenAI-compatible endpoints)

public struct OpenAIProvider: LLMProvider {
    public var name: String { "OpenAI" }
    public var apiKey: String
    public var model: String
    public var endpoint: URL
    var session: URLSession

    public init(apiKey: String, model: String, endpoint: URL = URL(string: "https://api.openai.com/v1/chat/completions")!, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.model = model
        self.endpoint = endpoint
        self.session = session
    }

    private struct RequestBody: Encodable {
        struct ResponseFormat: Encodable { var type: String }
        var model: String
        var messages: [ChatMessage]
        var response_format: ResponseFormat
    }

    private struct ResponseBody: Decodable {
        struct Choice: Decodable { var message: ChatMessage }
        var choices: [Choice]
    }

    public func complete(system: String, user: String) async throws -> String {
        let data = try await HTTP.postJSON(
            endpoint,
            headers: ["Authorization": "Bearer \(apiKey)"],
            body: RequestBody(
                model: model,
                messages: [ChatMessage(role: "system", content: system), ChatMessage(role: "user", content: user)],
                response_format: .init(type: "json_object")),
            session: session)
        guard let text = try JSONDecoder().decode(ResponseBody.self, from: data).choices.first?.message.content, !text.isEmpty else {
            throw LLMError.emptyResponse
        }
        return text
    }
}

// MARK: - Ollama (fully local)

public struct OllamaProvider: LLMProvider {
    public var name: String { "Ollama" }
    public var model: String
    public var baseURL: URL
    var session: URLSession

    public init(model: String, baseURL: URL = URL(string: "http://localhost:11434")!, session: URLSession = .shared) {
        self.model = model
        self.baseURL = baseURL
        self.session = session
    }

    private struct RequestBody: Encodable {
        var model: String
        var messages: [ChatMessage]
        var stream: Bool
        var format: String
    }

    private struct ResponseBody: Decodable {
        var message: ChatMessage
    }

    public func complete(system: String, user: String) async throws -> String {
        let data = try await HTTP.postJSON(
            baseURL.appending(path: "api/chat"),
            headers: [:],
            body: RequestBody(
                model: model,
                messages: [ChatMessage(role: "system", content: system), ChatMessage(role: "user", content: user)],
                stream: false,
                format: "json"),
            session: session,
            timeout: 180)
        let text = try JSONDecoder().decode(ResponseBody.self, from: data).message.content
        guard !text.isEmpty else { throw LLMError.emptyResponse }
        return text
    }
}
