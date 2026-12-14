# Admin Console (Module M15) — added to the push-alert-trigger code

The Admin Console from the admin-console build, ported onto this branch.
**All console data comes from Firebase**: every list, overview figure and the
live fleet view are direct Realtime Database streams. Demo mode still works
(`admin@example.test`, any password, `--dart-define=USE_DEMO_DATA=true`) with
the functional mock backend; in a live run the console shows real RTDB data.

## How it works

- **Reads (direct RTDB):** `FirebaseAdminRepository.watch*` streams —
  `users`, `helmets` (+ `current`/`currentAssessment` for the Live tab),
  `sites`, `config/helmets/<id>` thresholds, `adminAudit`, recent `alerts`,
  and `.info/connected`. New database rules grant administrators these
  fleet-wide reads (see `database.rules.json`).
- **Writes (backend API):** create/edit/deactivate/delete users, role and
  assignment changes, helmet register/assign/site/retire/secret-rotation,
  site upsert + supervisor lists, threshold updates. The app POSTs to
  `/v1/admin/<operation>` on the same AWS API as alert actions
  (`aws/admin/`), which verifies the Firebase ID token, re-checks the
  administrator role against the database, and executes
  `functions/src/admin_service.js` — the exact module the Firebase
  `admin*` callables in `functions/index.js` wrap, so both paths share the
  guards (no self-demotion, never delete/demote the last administrator) and
  every operation writes an `/adminAudit` entry.
- **Helmet secrets:** admin-registered helmets store their device credential
  in backend-only `/deviceSecrets/<helmetId>`; ingestion now falls back to it
  when a helmet is not in the `HELMET_DEVICE_SECRETS` env registry
  (`secretRegistryWithDatabaseFallback` in `telemetry_ingestion.js`). Env
  registry entries always win and are verified exactly as before.
- **Entry point:** role selection now has an Administrator card →
  invite-only admin sign-in → the app routes administrators straight into
  `AdminConsoleScreen` (the old "portal is not part of this phase"
  placeholder is gone). Sign-up still creates worker accounts only.

## One-time setup for live use

1. Deploy the rules (works on the Spark plan):
   `firebase deploy --only database`
2. Redeploy the AWS SAM stack (`aws/template.yaml`) the same way the
   alert-actions service was deployed — it now also creates the
   `smart-safety-staging-admin` Lambda with the 14 `/v1/admin/*` routes.
   No new secrets: it reuses the existing SSM configuration parameter.
3. Create the first administrator (once), from `functions/`:
   `npm install`
   `node scripts/bootstrap_admin.mjs serviceAccount.json <admin email> "<display name>"`
   Open the printed password-setup link, then sign in through the
   Administrator portal. (Never commit the service-account file.)
4. When the Firebase Blaze block clears, `firebase deploy --only functions`
   additionally enables the same operations as `admin*` callables.

## Verified

- Flutter: analyze clean, 206/206 tests (incl. admin console, live fleet,
  mock repository, role-selection and demo-boot tests).
- Functions: 112/112 (incl. the admin service suite).
- AWS ingestion: 9/9. AWS admin adapter: 6/6.
- Demo web build succeeds.
