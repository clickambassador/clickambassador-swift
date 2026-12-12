import Foundation

/// The `pagination` object of a list answer. The API has three shapes (offset with `total`, offset
/// with `hasMore`, and `page` with `hasMore`); the fields a list does not send are `nil`.
public struct PageInfo: Codable, Hashable, Sendable {
  public let limit: Int?
  public let offset: Int?
  public let total: Int?
  public let hasMore: Bool?
  public let page: Int?
  public let pageSize: Int?
}

/// One page of a list.
public struct Page<Item: Decodable & Sendable>: Decodable, Sendable {
  public let data: [Item]
  public let pagination: PageInfo
}

enum PaginationStyle: Sendable {
  case offset
  case page
}

extension ClickAmbassadorClient {
  /// Every item of a paginated list, fetched page by page as the sequence is consumed.
  func paginate<Item: Decodable & Sendable>(
    _ operationId: String, path: [String: String] = [:], query: [String: String], style: PaginationStyle,
    options: RequestOptions
  ) -> AsyncThrowingStream<Item, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          var query = query
          var offset = query["offset"].flatMap { Int($0) } ?? 0
          var page = query["page"].flatMap { Int($0) } ?? 1
          while true {
            switch style {
            case .offset: query["offset"] = String(offset)
            case .page: query["page"] = String(page)
            }
            let result = try await call(operationId, path: path, query: query, options: options)
              .decode(Page<Item>.self)
            for item in result.data { continuation.yield(item) }
            let count = result.data.count
            if count == 0 { break }
            if let hasMore = result.pagination.hasMore {
              if !hasMore { break }
            } else if let total = result.pagination.total {
              if (result.pagination.offset ?? offset) + count >= total { break }
            } else if let limit = result.pagination.limit, count < limit {
              break
            }
            offset += count
            page += 1
            try Task.checkCancellation()
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}
