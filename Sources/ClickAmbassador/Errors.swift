import Foundation

/// Every failure this package throws: an error answered by the API (`status` is set), or one raised
/// locally (`connection`, `decoding`, and `invalid` for a call that cannot be built).
public struct ClickAmbassadorError: Error, Sendable, CustomStringConvertible {
  public enum Code: String, Sendable {
    case unauthorized
    case forbidden
    case notFound = "not_found"
    case invalid
    case conflict
    case rateLimited = "rate_limited"
    case unsupported
    case `internal`
    /// The request never got an answer (network failure or timeout).
    case connection
    /// The answer did not match the type this package expected.
    case decoding
    /// An `error.code` this version of the package does not know; see `rawCode`.
    case unknown
  }

  /// One entry of `error.details`: which input field failed and why.
  public struct Detail: Codable, Hashable, Sendable {
    public let path: String
    public let message: String
  }

  public let code: Code
  /// `error.code` exactly as the API sent it.
  public let rawCode: String
  /// HTTP status; `nil` when the request never got an answer.
  public let status: Int?
  public let message: String
  /// Field errors of an `invalid` answer.
  public let details: [Detail]
  /// Value of the response's request id header, when the API sent one.
  public let requestId: String?
  /// Seconds the API asked to wait (`Retry-After`), on `rate_limited`.
  public let retryAfter: TimeInterval?

  public init(
    code: Code, rawCode: String? = nil, status: Int? = nil, message: String, details: [Detail] = [],
    requestId: String? = nil, retryAfter: TimeInterval? = nil
  ) {
    self.code = code
    self.rawCode = rawCode ?? code.rawValue
    self.status = status
    self.message = message
    self.details = details
    self.requestId = requestId
    self.retryAfter = retryAfter
  }

  public var description: String {
    var out = "ClickAmbassadorError(\(rawCode)"
    if let status { out += ", status \(status)" }
    out += "): \(message)"
    for d in details { out += "\n  \(d.path): \(d.message)" }
    if let requestId { out += " [request \(requestId)]" }
    return out
  }

  private struct Envelope: Decodable {
    struct Body: Decodable {
      let code: String
      let message: String
      let details: [Detail]?
    }
    let error: Body
  }

  static func from(_ response: APIResponse) -> ClickAmbassadorError {
    let retryAfter = response.headers["retry-after"].flatMap(TimeInterval.init)
    if let e = try? JSONDecoder().decode(Envelope.self, from: response.body) {
      return ClickAmbassadorError(
        code: Code(rawValue: e.error.code) ?? .unknown, rawCode: e.error.code, status: response.statusCode,
        message: e.error.message, details: e.error.details ?? [], requestId: response.requestId,
        retryAfter: retryAfter)
    }
    // Not the API's envelope (a proxy or gateway answered): map the status.
    let code: Code
    switch response.statusCode {
    case 401: code = .unauthorized
    case 403: code = .forbidden
    case 404: code = .notFound
    case 409: code = .conflict
    case 422: code = .invalid
    case 429: code = .rateLimited
    case 501: code = .unsupported
    default: code = response.statusCode >= 500 ? .internal : .unknown
    }
    return ClickAmbassadorError(
      code: code, status: response.statusCode, message: "HTTP \(response.statusCode)",
      requestId: response.requestId, retryAfter: retryAfter)
  }
}
