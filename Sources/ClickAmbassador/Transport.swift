import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Sends one HTTP request. The default is `URLSessionTransport`; pass your own to the client to
/// test without a network or to route through your own stack.
public protocol HTTPTransport: Sendable {
  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
  private let session: URLSession

  public init(session: URLSession = .shared) {
    self.session = session
  }

  public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    // shortcut: a cancelled Swift task does not abort the request in flight (it ends at the timeout);
    // dataTask + continuation is used because URLSession's async API is not on every Linux toolchain.
    try await withCheckedThrowingContinuation { continuation in
      session.dataTask(with: request) { data, response, error in
        if let http = response as? HTTPURLResponse {
          continuation.resume(returning: (data ?? Data(), http))
        } else {
          continuation.resume(throwing: error ?? URLError(.badServerResponse))
        }
      }.resume()
    }
  }
}

/// Per-call settings. Everything is optional.
public struct RequestOptions: Sendable {
  /// Sent as `Idempotency-Key` on a mutating call. Left `nil`, a fresh key is generated per call
  /// (and reused for its retries).
  public var idempotencyKey: String?
  /// Use this token for this call instead of the client's (for example a campaign's conversion secret).
  public var apiKey: String?
  public var timeout: TimeInterval?
  public var maxRetries: Int?
  /// Extra request headers, for example `["Accept": "text/csv"]`.
  public var headers: [String: String]

  public init(
    idempotencyKey: String? = nil, apiKey: String? = nil, timeout: TimeInterval? = nil, maxRetries: Int? = nil,
    headers: [String: String] = [:]
  ) {
    self.idempotencyKey = idempotencyKey
    self.apiKey = apiKey
    self.timeout = timeout
    self.maxRetries = maxRetries
    self.headers = headers
  }
}

/// A successful answer before it is decoded.
public struct APIResponse: Sendable {
  public let statusCode: Int
  /// Header names in lower case.
  public let headers: [String: String]
  public let body: Data

  public var requestId: String? { headers["x-request-id"] ?? headers["request-id"] ?? headers["cf-ray"] }
  /// True when the API answered a dry run: nothing was changed.
  public var isDryRun: Bool { headers["x-dry-run"] == "true" }
  /// True when the API replayed the stored result of an earlier call with the same Idempotency-Key.
  public var isIdempotentReplay: Bool { headers["idempotency-replayed"] == "true" }
  /// The body as text (CSV reports).
  public var text: String { String(decoding: body, as: UTF8.self) }

  /// Decodes the whole body.
  public func decode<T: Decodable>(_ type: T.Type = T.self) throws -> T {
    do {
      return try JSONCoding.decoder().decode(type, from: body)
    } catch {
      throw ClickAmbassadorError(
        code: .decoding, status: statusCode, message: "Could not decode the response: \(error)",
        requestId: requestId)
    }
  }

  /// Decodes the `data` member of the body.
  public func data<T: Decodable>(_ type: T.Type = T.self) throws -> T {
    try decode(DataEnvelope<T>.self).data
  }
}

struct DataEnvelope<T: Decodable>: Decodable {
  let data: T
}

enum JSONCoding {
  private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
    let f = ISO8601DateFormatter()
    f.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
    return f
  }

  static func string(from date: Date) -> String {
    formatter(fractional: true).string(from: date)
  }

  static func decoder() -> JSONDecoder {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .custom { decoder in
      let c = try decoder.singleValueContainer()
      let s = try c.decode(String.self)
      if let date = formatter(fractional: true).date(from: s) ?? formatter(fractional: false).date(from: s) {
        return date
      }
      throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not an ISO 8601 date-time: \(s)")
    }
    return d
  }

  static func encoder() -> JSONEncoder {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys]
    e.dateEncodingStrategy = .custom { date, encoder in
      var c = encoder.singleValueContainer()
      try c.encode(string(from: date))
    }
    return e
  }
}
