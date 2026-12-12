import XCTest

@testable import ClickAmbassador

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

final class ClientTests: XCTestCase {
  let campaignPage: JSONValue = ["data": [], "pagination": ["limit": 25, "offset": 0, "total": 0]]

  func testSendsTokenUserAgentAndNoIdempotencyKeyOnReads() async throws {
    let (client, mock) = mockClient([.init(body: json(campaignPage))])
    _ = try await client.campaigns.list(status: "active")
    let request = mock.requests[0]
    XCTAssertEqual(request.url?.absoluteString, "https://api.test/api/v1/campaigns?status=active")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ca_org_test")
    XCTAssertEqual(
      request.value(forHTTPHeaderField: "User-Agent"), "clickambassador-swift/\(clickAmbassadorSDKVersion)")
    XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
  }

  func testMutationGetsOneIdempotencyKeyKeptAcrossRetries() async throws {
    let (client, mock) = mockClient([
      .init(status: 503, body: json(["error": ["code": "internal", "message": "down"]])),
      .init(error: URLError(.networkConnectionLost)),
      .init(body: json(["data": ["marked": 1]])),
    ])
    _ = try await client.rawRequest("notifications.mark_read")
    XCTAssertEqual(mock.requests.count, 3)
    let keys = Set(mock.requests.map { $0.value(forHTTPHeaderField: "Idempotency-Key") ?? "" })
    XCTAssertEqual(keys.count, 1)
    XCTAssertFalse(keys.contains(""))
  }

  func testCallerIdempotencyKeyWins() async throws {
    let (client, mock) = mockClient([.init(body: json(["data": [:]]))])
    _ = try await client.rawRequest("notifications.mark_read", options: .init(idempotencyKey: "mine"))
    XCTAssertEqual(mock.requests[0].value(forHTTPHeaderField: "Idempotency-Key"), "mine")
  }

  func testRetriesRateLimitThenGivesUpWithTypedError() async throws {
    let limited = MockTransport.Reply(
      status: 429, headers: ["Retry-After": "0", "X-Request-Id": "req_1"],
      body: json(["error": ["code": "rate_limited", "message": "slow down"]]))
    let (client, mock) = mockClient([limited])
    do {
      _ = try await client.campaigns.list()
      XCTFail("expected an error")
    } catch let error as ClickAmbassadorError {
      XCTAssertEqual(error.code, .rateLimited)
      XCTAssertEqual(error.status, 429)
      XCTAssertEqual(error.retryAfter, 0)
      XCTAssertEqual(error.requestId, "req_1")
    }
    XCTAssertEqual(mock.requests.count, 3)  // first attempt + maxRetries
  }

  func testDoesNotRetryClientErrorsOrUnsupported() async throws {
    for (status, code, expected) in [
      (422, "invalid", ClickAmbassadorError.Code.invalid), (404, "not_found", .notFound),
      (501, "unsupported", .unsupported), (401, "unauthorized", .unauthorized), (403, "forbidden", .forbidden),
      (409, "conflict", .conflict), (500, "internal", .internal),
    ] {
      let body: JSONValue = [
        "error": ["code": .string(code), "message": "no", "details": [["path": "name", "message": "Required"]]]
      ]
      let (client, mock) = mockClient([.init(status: status, body: json(body))])
      do {
        _ = try await client.campaigns.list(options: .init(maxRetries: status == 500 ? 0 : nil))
        XCTFail("expected an error")
      } catch let error as ClickAmbassadorError {
        XCTAssertEqual(error.code, expected)
        XCTAssertEqual(error.details.first?.path, "name")
      }
      XCTAssertEqual(mock.requests.count, 1, "status \(status)")
    }
  }

  func testNonEnvelopeErrorIsMappedFromStatus() async throws {
    let (client, _) = mockClient([.init(status: 404, body: Data("<html>".utf8))])
    do {
      _ = try await client.me.get()
      XCTFail("expected an error")
    } catch let error as ClickAmbassadorError {
      XCTAssertEqual(error.code, .notFound)
    }
  }

  func testDryRunAddsTheQueryParameter() async throws {
    let fixture = try Fixture("campaigns.publish")
    _ = try await fixture.client.campaigns.publish(id: "c1", dryRun: true)
    XCTAssertEqual(fixture.mock.requests[0].url?.query, "dry_run=true")
  }

  func testGenericRequestRoutesPathQueryAndBody() async throws {
    let (client, mock) = mockClient([.init(body: json(["data": ["id": "c1"]]))])
    let result = try await client.request(
      "campaigns.update", params: ["id": "c 1", "name": "New", "budgetCents": 1500])
    XCTAssertEqual(result["data"]?["id"]?.stringValue, "c1")
    let request = mock.requests[0]
    XCTAssertEqual(request.url?.absoluteString, "https://api.test/api/v1/campaigns/c%201")
    let sent = try JSONDecoder().decode(JSONValue.self, from: request.httpBody!)
    XCTAssertEqual(sent, ["name": "New", "budgetCents": 1500])  // cents stay an integer

    _ = try await client.request("campaigns.list", params: ["status": "draft", "limit": 5])
    XCTAssertEqual(mock.requests[1].url?.query, "limit=5&status=draft")

    do {
      _ = try await client.request("campaigns.nope")
      XCTFail("expected an error")
    } catch let error as ClickAmbassadorError {
      XCTAssertEqual(error.code, .invalid)
    }
  }

  func testPaginationWalksOffsetPagesUntilTotal() async throws {
    func page(_ ids: [String], offset: Int) -> MockTransport.Reply {
      let rows = ids.map { id -> JSONValue in
        [
          "id": .string(id), "name": "n", "type": "clipping", "status": "active", "accessMode": "public",
          "currency": "USD", "budgetCents": 1, "paidCents": 0, "createdAt": "2026-01-02T03:04:05.678Z",
          "spendCents": 0, "participants": 0, "views": 0, "conversions": 0,
        ]
      }
      return .init(
        body: json(["data": .array(rows), "pagination": ["limit": 2, "offset": .integer(offset), "total": 3]]))
    }
    let (client, mock) = mockClient([page(["a", "b"], offset: 0), page(["c"], offset: 2)])
    var ids: [String] = []
    for try await campaign in client.campaigns.listAll(limit: 2) { ids.append(campaign.id) }
    XCTAssertEqual(ids, ["a", "b", "c"])
    XCTAssertEqual(mock.requests.map { $0.url?.query }, ["limit=2&offset=0", "limit=2&offset=2"])
  }

  func testPaginationWalksNumberedPagesUntilHasMoreIsFalse() async throws {
    func page(_ n: Int, more: Bool) -> MockTransport.Reply {
      .init(
        body: json(["data": ["tech"], "pagination": ["page": .integer(n), "pageSize": 1, "hasMore": .bool(more)]]))
    }
    let (client, mock) = mockClient([page(1, more: true), page(2, more: false)])
    let stream: AsyncThrowingStream<String, Error> = client.paginate(
      "public.campaigns.list", query: [:], style: .page, options: .init())
    var count = 0
    for try await _ in stream { count += 1 }
    XCTAssertEqual(count, 2)
    XCTAssertEqual(mock.requests.map { $0.url?.query }, ["page=1", "page=2"])
  }

  func testDatesDecodeWithAndWithoutFractionalSeconds() throws {
    let dates = try JSONCoding.decoder().decode(
      [Date].self, from: Data(#"["2026-01-02T03:04:05.678Z","2026-01-02T03:04:05Z"]"#.utf8))
    XCTAssertEqual(dates[0].timeIntervalSince(dates[1]), 0.678, accuracy: 0.0001)
  }

  func testOperationTableMatchesTheVendoredDocument() {
    XCTAssertEqual(OperationInfo.all.count, OperationInfo.list.count)
    XCTAssertEqual(OperationInfo.all["campaigns.fund"]?.movesMoney, true)
    XCTAssertEqual(OperationInfo.all["public.campaigns.list"]?.isPublic, true)
    XCTAssertFalse(ClickAmbassadorClient.apiVersion.isEmpty)
  }
}
