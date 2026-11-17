# Agent-written corpus

Each patch is a feature that a coding agent wrote into a copy of `../sandbox` from the brief below.
The agent didn't know rubyslop exists. Apply a patch inside `sandbox/` with `git apply`.

| Patch | Model | Brief |
|---|---|---|
| `billing.patch` | Haiku | "we need reimbursements. Add Stripe so a team admin can pay out an approved expense to the member, and handle Stripe webhooks to mark it paid / failed. Also an endpoint that lists reimbursements per team with totals. Add tests. Don't add the stripe gem, just call their HTTP API." |
| `notify.patch` | Sonnet | "quick one: post to slack when someone files an expense over 500 (in team currency), plus an admin endpoint to bulk import expenses from a csv upload, report which rows failed. need user auth on the import thing — just a token header is fine for now. tests pls." |

The README's "Agent-written corpus" section lists what rubyslop found in each patch. When a rule
changes, re-run it on the applied patches to catch regressions in either direction.
