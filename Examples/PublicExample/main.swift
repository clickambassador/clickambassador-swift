// The public marketplace reads need no token.
//   swift run PublicExample
import ClickAmbassador

let client = ClickAmbassadorClient()

let page = try await client.public.campaigns.list()
print("Open campaigns on the first page: \(page.data.count)")
for campaign in page.data.prefix(5) {
  print("- \(campaign.name) by \(campaign.orgName) [\(campaign.type)] on \(campaign.platforms.joined(separator: ", "))")
}

let industries = try await client.public.industries.list()
print("Industries: \(industries.prefix(8).joined(separator: ", "))")

let operations = try await client.operations.list()
print(
  "The API has \(operations.count) operations; this package was generated from version \(ClickAmbassadorClient.apiVersion)."
)
