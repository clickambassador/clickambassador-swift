# Click Ambassador for Swift

The official Swift package for the [Click Ambassador](https://clickambassador.com) API. Click Ambassador is a
creator-distribution marketplace: businesses run clipping campaigns (paid per verified view) and ambassador campaigns
(paid per referral outcome); creators join, publish, earn and get paid. Everything a business or a creator can do in the
dashboard is an API operation, and this package has all of them, typed.

- Swift 5.9+, `async`/`await` on `URLSession`, `Codable` models, `AsyncSequence` pagination. No dependencies.
- macOS 12+, iOS 15+, tvOS 15+, watchOS 8+ and Linux.
- Generated from version **1.0.0** of the API document (`ClickAmbassadorClient.apiVersion`; the snapshot is
  [`openapi/openapi.json`](openapi/openapi.json)).

## Install

Swift Package Manager resolves the package straight from this repository; a tag is a release.

```swift
// Package.swift
dependencies: [
  .package(url: "https://github.com/clickambassador/clickambassador-swift.git", from: "0.1.1")
],
targets: [
  .target(name: "MyApp", dependencies: [.product(name: "ClickAmbassador", package: "clickambassador-swift")])
]
```

In Xcode: File > Add Package Dependencies, then paste `https://github.com/clickambassador/clickambassador-swift.git`.

## Quickstart

Create a token on the Developers page of the dashboard and put it in `CLICKAMBASSADOR_API_KEY`. An organization token
(`ca_org_…`) acts as a member inside one organization; a personal creator token (`ca_cre_…`) acts as one creator.

### As a business

```swift
import ClickAmbassador

let client = ClickAmbassadorClient()  // or ClickAmbassadorClient(apiKey: "ca_org_…")

let me = try await client.me.get()
print(me.organization?.name ?? "", me.scopes)

let draft = try await client.campaigns.create(
  .init(name: "Spring launch clips", budgetCents: 50_000, type: "clipping"))

// Check that it could be published, without publishing.
let preview = try await client.campaigns.publish(id: draft.id, dryRun: true)

for try await campaign in client.campaigns.listAll(status: "active") {
  print(campaign.name, campaign.spendCents, campaign.currency)
}
```

### As a creator

```swift
import ClickAmbassador

let client = ClickAmbassadorClient()  // or ClickAmbassadorClient(apiKey: "ca_cre_…")

let balance = try await client.creator.balance.get()
print("Available: \(balance.availableCents) cents")

let open = try await client.marketplace.campaigns.search(type: "clipping", availableOnly: true)
for try await joined in client.creator.campaigns.listAll() {
  print(joined.campaign.name, joined.participation.status)
}
```

### Without a token: the public marketplace

```swift
let client = ClickAmbassadorClient()
let campaigns = try await client.public.campaigns.list()
let creator = try await client.public.creators.get(username: "somecreator")
```

Runnable versions are in [`Examples/`](Examples): `swift run PublicExample`, `swift run BusinessExample`,
`swift run CreatorExample`.

## How the surface is shaped

Operation ids map one to one to methods: `campaigns.program.check` is `client.campaigns.program.check(id:)`,
`creator.publications.submit` is `client.creator.publications.submit(_:)`. Path parameters and required query
parameters are labelled arguments, the JSON body is one generated `…Params` struct, optional query parameters follow,
and every method ends with `options:`. Each method's documentation names its operation id, scope and flags.

Any operation can also be called by id with one flat set of parameters, which is what the
[operations index](https://clickambassador.com/api/v1/operations) describes:

```swift
let result = try await client.request("campaigns.update", params: ["id": "…", "name": "New name"])
let csv = try await client.rawRequest(
  "analytics.organization.get", params: ["report": "financial"], options: .init(headers: ["Accept": "text/csv"])
).text
```

`OperationInfo.all` is the generated table of every operation (method, path, audience, scopes, flags).

Model names are the schema names of the API document. A few (`Thread`, `Notification`, `Message`) also exist in
Foundation; write `ClickAmbassador.Thread` if you need to name one where both are imported.

## Authentication

| Setting | Argument | Environment variable | Default |
| --- | --- | --- | --- |
| Token | `apiKey:` | `CLICKAMBASSADOR_API_KEY` | none (public reads only) |
| Base URL | `baseURL:` | `CLICKAMBASSADOR_BASE_URL` | `https://clickambassador.com` |
| Timeout per attempt | `timeout:` | | 30 seconds |
| Retries | `maxRetries:` | | 2 |

The argument wins over the environment. `RequestOptions(apiKey:)` uses another token for one call (for example a
campaign's conversion secret with `conversions.report`). Requests are sent with
`User-Agent: clickambassador-swift/<version>`.

## Errors

Every failure is a `ClickAmbassadorError`:

```swift
do {
  try await client.campaigns.publish(id: id)
} catch let error as ClickAmbassadorError {
  switch error.code {
  case .invalid: print(error.details)       // [{ path, message }] for each rejected field
  case .conflict: print(error.message)      // the state machine refused
  case .rateLimited: print(error.retryAfter ?? 0)
  default: print(error.status ?? 0, error.rawCode, error.requestId ?? "")
  }
}
```

| `code` | Status | Meaning |
| --- | --- | --- |
| `.invalid` | 422 | Input fails its schema or the domain rejects it; `details` lists the fields |
| `.unauthorized` | 401 | No token, or one that is unknown, revoked or expired |
| `.forbidden` | 403 | Missing scope, wrong audience, role too low, daily cap reached |
| `.notFound` | 404 | No such thing, or it belongs to another organization or creator |
| `.conflict` | 409 | The state machine refuses, or an Idempotency-Key was reused for another request |
| `.rateLimited` | 429 | More than 600 requests in a minute for this token |
| `.unsupported` | 501 | The platform cannot do it; never answered with invented data |
| `.internal` | 500 | A fault on the API's side |
| `.connection`, `.decoding` | none | Raised locally: no answer arrived, or the answer did not match the expected type |

## Pagination

A list method returns one page (`Page<Item>` with `data` and `pagination`). Its `…All` twin returns an
`AsyncThrowingStream` that fetches page after page as you iterate, for all three pagination shapes of the API:

```swift
let first = try await client.publications.list(campaignId: id, limit: 50)
print(first.pagination.total ?? 0)

for try await publication in client.publications.listAll(campaignId: id) { … }
```

## Idempotency and retries

Every mutating call carries an `Idempotency-Key`: the one you pass in `RequestOptions(idempotencyKey:)`, otherwise a
fresh UUID. The API replays the first result for 24 hours when the same key arrives again, and answers `conflict` when
the key arrives with a different request.

A call is retried (twice by default, exponential backoff with jitter, `Retry-After` honoured) on 429, on 5xx except
501, and on network errors, and only when repeating is safe: a read, or a call carrying an Idempotency-Key. Retries of
one call reuse its key. Operations that return a secret once (`tokens.create`) are not replayed by the API: a retry
after a lost answer ends in `conflict`.

## Dry run

Operations that support it take `dryRun: true`: the API validates and answers as the real call would (status 200,
`X-Dry-Run: true`) and changes nothing. The argument exists only on those operations; with `request(_:params:)`, pass
`dryRun: true`.

## Money safety

- Amounts are integer cents (`Int`) next to a currency. This package never converts them to floating point.
- Operations that move money (`campaigns.fund`, `orders.pay`, `creator.payouts.request`, …;
  `OperationInfo.all[id]?.movesMoney`) need the `money:write` scope in addition to their own, and count against the
  token's optional daily spending cap. Give an agent a token with a cap, and try the call with `dryRun: true` first
  where the operation supports it.
- Pass your own `idempotencyKey` for a payment you may repeat from your side (for example after a crash), so the
  second attempt cannot pay twice.

## Versioning

The package follows semantic versioning; `clickAmbassadorSDKVersion` is its version and
`ClickAmbassadorClient.apiVersion` the API document version it was generated from. The API adds and does not rename, so
enumerated values are typed as `String` (the allowed values are in each property's documentation) and unknown response
fields are ignored: a newer API does not break an older package.

## Development

```sh
python3 scripts/generate.py   # regenerate Sources/ClickAmbassador/Generated and the test fixtures from openapi/openapi.json
swift build && swift test     # the offline tests call every operation against a fixture derived from the API document
swift format lint --strict -r Package.swift Sources/ClickAmbassador/*.swift Tests/ClickAmbassadorTests/*.swift Examples
```

Hand-written code (transport, retries, errors, pagination) is in `Sources/ClickAmbassador/*.swift`; everything under
`Generated/` is rewritten by the generator. The `Sync spec` workflow fetches the live API document every day and opens
a pull request when it changed.

### Releasing

Set the version in `Sources/ClickAmbassador/Version.swift`, add a CHANGELOG entry, then push a `v<version>` tag. The
`Release` workflow builds the source archive, attests its build provenance and attaches it to a GitHub Release. There
is no registry to publish to and no secret to add: Swift Package Manager (and the
[Swift Package Index](https://swiftpackageindex.com/add-a-package), if the owner submits the repository URL there)
reads the tag. Verify a downloaded archive with:

```sh
gh attestation verify clickambassador-swift-0.1.1.tar.gz --repo clickambassador/clickambassador-swift
```

## Links

- Developer guide: https://clickambassador.com/developers
- API reference: https://clickambassador.com/developers/api
- OpenAPI document: https://clickambassador.com/api/v1/openapi.json
- For agents: https://clickambassador.com/llms.txt and the MCP server at `https://clickambassador.com/api/mcp`
- Security: [SECURITY.md](SECURITY.md) · License: [MIT](LICENSE)
