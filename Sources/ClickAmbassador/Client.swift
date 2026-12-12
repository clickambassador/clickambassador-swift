import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The Click Ambassador API client.
///
/// ```swift
/// let client = ClickAmbassadorClient()                      // token from CLICKAMBASSADOR_API_KEY
/// let business = ClickAmbassadorClient(apiKey: "ca_org_…")  // acts inside one organization
/// let creator = ClickAmbassadorClient(apiKey: "ca_cre_…")   // acts as one creator
/// ```
///
/// Operations are grouped by resource (`client.campaigns.create(...)`, `client.creator.campaigns.list()`,
/// `client.public.campaigns.list()`); `request(_:params:)` reaches any operation by id.
public struct ClickAmbassadorClient: Sendable {
  public static let defaultBaseURL = URL(string: "https://clickambassador.com")!

  public let apiKey: String?
  public let baseURL: URL
  /// Seconds before one attempt times out.
  public let timeout: TimeInterval
  /// Retries after the first attempt on 429, 5xx and network errors.
  public let maxRetries: Int
  let transport: any HTTPTransport
  /// Base of the exponential backoff, in seconds.
  var backoffBase: TimeInterval = 0.5

  /// - Parameters:
  ///   - apiKey: An organization token (`ca_org_…`) or a personal creator token (`ca_cre_…`).
  ///     Defaults to the `CLICKAMBASSADOR_API_KEY` environment variable. The public marketplace reads need none.
  ///   - baseURL: Defaults to `CLICKAMBASSADOR_BASE_URL`, then `https://clickambassador.com`.
  public init(
    apiKey: String? = nil, baseURL: URL? = nil, timeout: TimeInterval = 30, maxRetries: Int = 2,
    transport: any HTTPTransport = URLSessionTransport()
  ) {
    let env = ProcessInfo.processInfo.environment
    let key = apiKey ?? env["CLICKAMBASSADOR_API_KEY"]
    self.apiKey = (key?.isEmpty ?? true) ? nil : key
    self.baseURL =
      baseURL ?? env["CLICKAMBASSADOR_BASE_URL"].flatMap { $0.isEmpty ? nil : URL(string: $0) }
      ?? Self.defaultBaseURL
    self.timeout = timeout
    self.maxRetries = max(0, maxRetries)
    self.transport = transport
  }

  // MARK: Any operation by id

  /// Calls any operation by its id with one flat set of parameters: path parameters, query parameters
  /// and body fields together, as the API's operations index names them. Returns the decoded JSON body.
  ///
  /// ```swift
  /// let me = try await client.request("me.get")
  /// let page = try await client.request("campaigns.list", params: ["status": "active", "limit": 50])
  /// ```
  public func request(
    _ operationId: String, params: [String: JSONValue] = [:], dryRun: Bool = false,
    options: RequestOptions = .init()
  ) async throws -> JSONValue {
    try await rawRequest(operationId, params: params, dryRun: dryRun, options: options).decode(JSONValue.self)
  }

  /// Like `request(_:params:)` but returns the undecoded answer: status, headers and body bytes
  /// (use it with `headers: ["Accept": "text/csv"]` for the CSV reports).
  public func rawRequest(
    _ operationId: String, params: [String: JSONValue] = [:], dryRun: Bool = false,
    options: RequestOptions = .init()
  ) async throws -> APIResponse {
    let op = try operation(operationId)
    var rest = params
    var path: [String: String] = [:]
    for name in op.pathParameters {
      guard let value = rest.removeValue(forKey: name) else {
        throw ClickAmbassadorError(code: .invalid, message: "\(operationId) needs the path parameter `\(name)`")
      }
      path[name] = value.urlString
    }
    var query: [String: String] = [:]
    for name in op.queryParameters {
      if let value = rest.removeValue(forKey: name), value != .null { query[name] = value.urlString }
    }
    if !rest.isEmpty && !op.hasBody {
      let unknown = rest.keys.sorted().joined(separator: ", ")
      throw ClickAmbassadorError(code: .invalid, message: "\(operationId) takes no parameter named \(unknown)")
    }
    return try await call(
      operationId, path: path, query: query, body: op.hasBody ? JSONValue.object(rest) : nil, dryRun: dryRun,
      options: options)
  }

  // MARK: Transport, retries, errors

  func operation(_ id: String) throws -> OperationInfo {
    guard let op = OperationInfo.all[id] else {
      throw ClickAmbassadorError(code: .invalid, message: "Unknown operation id: \(id)")
    }
    return op
  }

  func call(
    _ operationId: String, path: [String: String] = [:], query: [String: String] = [:],
    body: (any Encodable)? = nil, dryRun: Bool = false, options: RequestOptions
  ) async throws -> APIResponse {
    let op = try operation(operationId)

    var resolved = op.path
    let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
    for (name, value) in path {
      let escaped = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
      resolved = resolved.replacingOccurrences(of: "{\(name)}", with: escaped)
    }
    var base = baseURL.absoluteString
    while base.hasSuffix("/") { base.removeLast() }
    guard var components = URLComponents(string: base + resolved) else {
      throw ClickAmbassadorError(code: .invalid, message: "Could not build the URL for \(operationId)")
    }
    var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
    if dryRun { items.append(URLQueryItem(name: "dry_run", value: "true")) }
    if !items.isEmpty {
      components.queryItems = items.sorted { $0.name < $1.name }
      // URLComponents leaves "+" as it is, and servers read it as a space.
      components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }
    guard let url = components.url else {
      throw ClickAmbassadorError(code: .invalid, message: "Could not build the URL for \(operationId)")
    }

    var request = URLRequest(url: url)
    request.httpMethod = op.method
    request.timeoutInterval = options.timeout ?? timeout
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("clickambassador-swift/\(clickAmbassadorSDKVersion)", forHTTPHeaderField: "User-Agent")
    if let key = options.apiKey ?? apiKey {
      request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }
    if let body {
      do {
        request.httpBody = try JSONCoding.encoder().encode(body)
      } catch {
        throw ClickAmbassadorError(code: .invalid, message: "Could not encode the request body: \(error)")
      }
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    var idempotencyKey: String? = nil
    if op.mutates {
      idempotencyKey = options.idempotencyKey ?? UUID().uuidString.lowercased()
      request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
    }
    for (name, value) in options.headers { request.setValue(value, forHTTPHeaderField: name) }

    // A retry is safe only when repeating cannot act twice: a read, or a call the server deduplicates by key.
    let retryable = !op.mutates || op.idempotent || idempotencyKey != nil
    let retries = retryable ? max(0, options.maxRetries ?? maxRetries) : 0
    var attempt = 0
    while true {
      let response: APIResponse
      do {
        let (data, http) = try await transport.send(request)
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields { headers["\(name)".lowercased()] = "\(value)" }
        response = APIResponse(statusCode: http.statusCode, headers: headers, body: data)
      } catch {
        if error is CancellationError { throw error }
        if attempt < retries {
          try await sleep(attempt: attempt, retryAfter: nil)
          attempt += 1
          continue
        }
        throw ClickAmbassadorError(code: .connection, message: "The request did not complete: \(error)")
      }
      if (200..<300).contains(response.statusCode) { return response }
      let failure = ClickAmbassadorError.from(response)
      let transient = response.statusCode == 429 || (response.statusCode >= 500 && response.statusCode != 501)
      if transient && attempt < retries {
        try await sleep(attempt: attempt, retryAfter: failure.retryAfter)
        attempt += 1
        continue
      }
      throw failure
    }
  }

  /// Waits `Retry-After` when the server names it, otherwise exponential backoff with jitter.
  private func sleep(attempt: Int, retryAfter: TimeInterval?) async throws {
    let backoff = min(8, backoffBase * pow(2, Double(attempt))) * Double.random(in: 0.5...1)
    let seconds = retryAfter.map { min(max(0, $0), 60) } ?? backoff
    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
  }
}
