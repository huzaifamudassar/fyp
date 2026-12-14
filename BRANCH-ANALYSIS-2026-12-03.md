# feature/push-alert-trigger — complete analysis + Admin Console state

Analyzed 2026-12-03 against the live remote: the branch has **not
moved** since the last check — `origin/feature/push-alert-trigger`
is still at `6813bb8` ("Fix resolve: use currentAssessment for
hazard-cleared check and return readable reasons"). Everything
below describes that branch plus the local working-copy additions
(branch fixes 2026-11-22, Admin Console port 2026-11-22, LoRa
in-app simulation 2026-12-03). GitHub itself is untouched.

## What the branch is

- **App (Flutter, "Midnight Signal" design):** supervisor, worker
  and administrator roles; RTDB-streamed dashboards; OpenStreetMap
  (flutter_map, keyless); worker phone-GPS tracking with the
  resilient tracker (restart + error-streak handling).
- **Firmware (ESP32):** schema 2.0 telemetry (9 fall features @
  50 Hz, six instantaneous motion fields), MQ-7 on GPIO34 and
  MQ-135 on GPIO35, adaptive gas baseline with threshold alarm
  (branch commits `ca1a627`, `0624ec8`).
- **Firebase:** Auth, Realtime Database + `database.rules.json`
  (strict scoped rules; this copy adds the admin nodes —
  administrator fleet reads, `adminAudit`, backend-only
  `deviceSecrets`), and a full Cloud Functions codebase.
- **AWS (SAM, `aws/template.yaml`) — the live backend path the
  team chose to avoid the Blaze block:** five Lambdas —
  **Inference** (FastAPI ML), **Ingestion** (HMAC ingest →
  assessment → alert creation), **Assistant**, **AlertActions**,
  **Admin** (added by the console port).

## Alerts & notifications — AWS, untouched (per instruction)

Alert actions and FCM push were moved to AWS by the branch itself
(commit `bf871f2`): the app calls `POST /v1/alerts/viewed|
acknowledge|resolve|retry-delivery` with the Firebase ID token;
the AlertActions Lambda verifies role + scope, runs the lifecycle
transitions, and sends FCM. **The Admin Console work changed
nothing in this path** — no working-tree changes under
`aws/alert-actions/` or in `functions/src/alert_delivery.js`, and
its suites pass (alert-actions 9/9, ingestion 9/9).

## Admin Console (M15) — integrated in this copy

- **App:** Administrator card on workspace selection (sign-up
  still creates worker accounts only; admin is invite-only),
  `AdminConsoleScreen` with 10 screens, demo admin
  `admin@example.test` backed by `MockAdminRepository`.
- **Reads:** direct RTDB streams (`FirebaseAdminRepository`) —
  users, helmets (+ live readings/assessments), sites, thresholds
  (`config/helmets/<id>`), audit log (`adminAudit`), recent alerts.
- **Writes:** the app's branch build has no `cloud_functions`
  dependency, so writes go through the **AWS AdminFunction**
  (14 `POST /v1/admin/*` routes in `aws/template.yaml`) wrapping
  the same `functions/src/admin_service.js` — token + administrator
  role verified per call, audit-logged, with the safety guards
  (no self role-change/deactivation/deletion, never demote/delete
  the last active administrator).
- **Firebase-native route also present:** the same 14 operations
  are exported as `admin*` callables in `functions/index.js`
  alongside `ingestTelemetry`, `assessTelemetry`, `submitAlert` —
  deployable now that Blaze is on, if the team later prefers them.
- **Device secrets:** one-time secrets in backend-only
  `/deviceSecrets`, with the ingestion fallback (env registry
  still wins).
- **Bootstrap:** `functions/scripts/bootstrap_admin.mjs` creates
  the first administrator from a service-account key.

## Verification (2026-12-03, this tree)

| Suite | Result |
|---|---|
| Flutter analyze | clean |
| Flutter tests | **210/210** (incl. 26 admin + 4 LoRa-simulation) |
| Firebase Functions (`functions/`) | **112/112** |
| AWS ingestion | **9/9** |
| AWS alert-actions | **9/9** |
| AWS admin adapter | **6/6** |
| Demo web build (`USE_DEMO_DATA=true`) | OK |

## What Blaze unblocks (deploy chain, in order)

1. `cd functions && npm install` (the shipped lockfile lacks
   `@firebase/app`; a plain install restores it).
2. Bootstrap the first admin:
   `node scripts/bootstrap_admin.mjs serviceAccount.json <email> "Name"`.
3. `firebase deploy --only functions` — **functions only.** Do NOT
   deploy `--only database` until the live-rules question is
   decided: this copy's rules are the strict production set, and
   publishing them on 2026-11-22 is what hid the live data (the
   data itself was never lost).
4. `sam build && sam deploy` in `aws/` so the AdminFunction exists
   — the app's admin writes depend on it.
5. Sign in through the Administrator card → live console.
6. Set the budget alert in Google Cloud Console → Billing →
   Budgets & alerts (it failed inside the upgrade flow again;
   the console route works once the account is active).

The deploy in step 3 is also the real proof the billing account
is open: in November the identical "Blaze plan" label still failed
at API enablement with "billing account is not open."
