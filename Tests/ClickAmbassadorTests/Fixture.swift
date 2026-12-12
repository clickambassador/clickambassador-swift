import Foundation
import XCTest

@testable import ClickAmbassador

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// A transport that answers from a queue and records what it was sent.
final class MockTransport: HTTPTransport, @unchecked Sendable {
  struct Reply {
    var status = 200
    var headers: [String: String] = [:]
    var body = Data("{}".utf8)
    var error: Error?
  }

  private let lock = NSLock()
  private var replies: [Reply]
  private(set) var requests: [URLRequest] = []

  init(_ replies: [Reply]) { self.replies = replies }

  private func next(_ request: URLRequest) -> Reply {
    lock.lock()
    defer { lock.unlock() }
    requests.append(request)
    return replies.count > 1 ? replies.removeFirst() : replies[0]
  }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let reply = next(request)
    if let error = reply.error { throw error }
    let http = HTTPURLResponse(
      url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
    return (reply.body, http)
  }
}

func json(_ value: JSONValue) -> Data { try! JSONEncoder().encode(value) }

func mockClient(_ replies: [MockTransport.Reply], apiKey: String? = "ca_org_test") -> (
  ClickAmbassadorClient, MockTransport
) {
  let mock = MockTransport(replies)
  var client = ClickAmbassadorClient(
    apiKey: apiKey, baseURL: URL(string: "https://api.test")!, maxRetries: 2, transport: mock)
  client.backoffBase = 0
  return (client, mock)
}

/// The request and response the generator derived from the API document for one operation
/// (Fixtures/operations.json), served by a mock transport.
struct Fixture {
  static let all: JSONValue = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
      "Fixtures/operations.json")
    return try! JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
  }()

  static func date(_ s: String) -> Date {
    try! JSONCoding.decoder().decode([Date].self, from: Data("[\"\(s)\"]".utf8))[0]
  }

  let id: String
  let spec: JSONValue
  let client: ClickAmbassadorClient
  let mock: MockTransport

  init(_ id: String) throws {
    self.id = id
    spec = try XCTUnwrap(Fixture.all[id], "no fixture for \(id)")
    (client, mock) = mockClient([
      .init(status: spec["status"]?.intValue ?? 200, body: json(spec["response"] ?? .null))
    ])
  }

  /// The example request body, decoded into the type the method takes.
  func body<T: Decodable>() throws -> T {
    try JSONCoding.decoder().decode(T.self, from: json(spec["body"] ?? .null))
  }

  /// The one request that was sent must be the one the API document describes.
  func verify(file: StaticString = #filePath, line: UInt = #line) throws {
    XCTAssertEqual(mock.requests.count, 1, file: file, line: line)
    let request = try XCTUnwrap(mock.requests.first)
    let components = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
    XCTAssertEqual(request.httpMethod, spec["method"]?.stringValue, file: file, line: line)

    var path = spec["path"]?.stringValue ?? ""
    for (name, value) in spec["pathParams"]?.objectValue ?? [:] {
      path = path.replacingOccurrences(of: "{\(name)}", with: value.urlString)
    }
    XCTAssertEqual(components.path, path, file: file, line: line)

    var sent: [String: String] = [:]
    for item in components.queryItems ?? [] { sent[item.name] = item.value }
    XCTAssertEqual(sent, (spec["query"]?.objectValue ?? [:]).mapValues(\.urlString), file: file, line: line)

    if let expected = spec["body"], expected != .null {
      let actual = try JSONDecoder().decode(JSONValue.self, from: try XCTUnwrap(request.httpBody))
      XCTAssertEqual(actual, expected, file: file, line: line)
    } else {
      XCTAssertNil(request.httpBody, file: file, line: line)
    }
    let mutates = spec["method"]?.stringValue != "GET"
    XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key") != nil, mutates, file: file, line: line)
  }
}
