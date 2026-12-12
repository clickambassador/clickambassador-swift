// Acting as a creator: a personal token (ca_cre_…) in CLICKAMBASSADOR_API_KEY.
//   CLICKAMBASSADOR_API_KEY=ca_cre_... swift run CreatorExample
// Reads only: who the token is, the balance, joined campaigns and a marketplace search.
import ClickAmbassador

let client = ClickAmbassadorClient()

do {
  let me = try await client.me.get()
  print("Token acts as @\(me.creator?.username ?? "?")")

  let balance = try await client.creator.balance.get()
  print("Available: \(balance.availableCents) cents (payout minimum \(balance.minPayoutCents) cents)")

  for try await joined in client.creator.campaigns.listAll() {
    print("- \(joined.group): \(joined.campaign.name) (\(joined.participation.status))")
  }

  let found = try await client.marketplace.campaigns.search(type: "clipping", availableOnly: true, limit: 5)
  for campaign in found.data {
    print("- open: \(campaign.name) by \(campaign.orgName)")
  }
} catch let error as ClickAmbassadorError {
  print("Failed: \(error)")
}
