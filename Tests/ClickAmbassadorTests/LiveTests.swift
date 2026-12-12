import XCTest

import ClickAmbassador

/// What Examples/PublicExample does, against the live API. These endpoints need no credentials
/// and change nothing. Skipped when the network is unreachable.
final class LiveTests: XCTestCase {
  func testPublicReadsAndUnauthorizedShape() async throws {
    let client = ClickAmbassadorClient(apiKey: "", maxRetries: 0)
    let page: Page<PublicCampaignCard>
    do {
      page = try await client.public.campaigns.list()
    } catch let error as ClickAmbassadorError where error.code == .connection {
      throw XCTSkip("offline: \(error.message)")
    }
    XCTAssertNotNil(page.pagination.hasMore)
    _ = try await client.public.industries.list()
    _ = try await client.public.categories.list()
    _ = try await client.public.levels.list()

    let operations = try await client.operations.list()
    XCTAssertFalse(operations.isEmpty)

    do {
      _ = try await ClickAmbassadorClient(apiKey: "ca_org_invalid", maxRetries: 0).me.get()
      XCTFail("expected unauthorized")
    } catch let error as ClickAmbassadorError {
      XCTAssertEqual(error.code, .unauthorized)
      XCTAssertEqual(error.status, 401)
    }
  }
}
