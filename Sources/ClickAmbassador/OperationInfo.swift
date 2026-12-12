/// What the API document says about one operation. `OperationInfo.all` (generated) is the table
/// every call is routed by.
public struct OperationInfo: Sendable, Hashable {
  /// Dot-case id, for example `campaigns.create`.
  public let id: String
  public let method: String
  /// Path template under the base URL, for example `/api/v1/campaigns/{id}`.
  public let path: String
  /// `business`, `creator` or `any`.
  public let audience: String
  /// Scopes the token must hold.
  public let scopes: [String]
  public let pathParameters: [String]
  public let queryParameters: [String]
  public let hasBody: Bool
  public let mutates: Bool
  /// Repeating the same input lands on the same state.
  public let idempotent: Bool
  public let destructive: Bool
  /// Needs `money:write` and counts against the token's daily cap.
  public let movesMoney: Bool
  public let supportsDryRun: Bool
  /// Needs no credentials.
  public let isPublic: Bool
}
