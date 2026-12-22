# Firebase Storage rules (Blaze plan)

The rules are in [`storage.rules`](storage.rules). Test: `rules_test/storage_rules.mjs` (command at its top).
Publish only these: `npx firebase-tools@14.27.0 deploy --only storage`.

## To avoid a surprise bill
- Google Cloud console → Billing → **Budgets & alerts** → create a budget of e.g. $1 with email alerts.
- Storage free tier (Blaze): 5 GB stored, ~1 GB download/day. The size limits in the rules cap single files.
