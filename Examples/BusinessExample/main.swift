// Acting as a business: an organization token (ca_org_…) in CLICKAMBASSADOR_API_KEY.
//   CLICKAMBASSADOR_API_KEY=ca_org_... swift run BusinessExample
// Creates a draft campaign and checks, as a dry run, whether it could be published. Moves no money.
import ClickAmbassador

let client = ClickAmbassadorClient()

do {
  let me = try await client.me.get()
  print("Token acts in \(me.organization?.name ?? "?") as \(me.organization?.role ?? "?"); scopes: \(me.scopes)")

  for try await campaign in client.campaigns.listAll(status: "active") {
    // Money is integer cents next to a currency.
    print("- \(campaign.name): spent \(campaign.spendCents) of \(campaign.budgetCents) \(campaign.currency) cents")
  }

  let draft = try await client.campaigns.create(
    .init(name: "Spring launch clips", budgetCents: 50_000, type: "clipping"))
  print("Created draft \(draft.id)")

  // dryRun: validates and answers as the real call would, changing nothing.
  let preview = try await client.campaigns.publish(id: draft.id, dryRun: true)
  print("A real publish would leave it \(preview.status)")
} catch let error as ClickAmbassadorError {
  // code, status, message, field details and the request id when the API sent one.
  print("Failed: \(error)")
}
