# Health Broget

Flutter Android/web nutrition journal with photo estimates, an assistant, reports, a water journal, scheduled push reminders and a secured super-admin portal.

[Website](https://broget-health-ai.web.app) · [Deployment guide](docs/RENDER.md) · [Architecture](ARCHITECTURE.md) · [Security policy](docs/SECURITY.md)

## Current stack

- Firebase Authentication manages accounts, verification and password-reset emails. Firebase App Check protects the production API.
- Google sign-in is available on web and Android. Android uses the registered release SHA-1 and refreshed Firebase OAuth configuration. Google-only accounts confirm sensitive actions with Google rather than a password.
- MongoDB stores all application data. Flutter accesses it only through the authenticated Node.js API.
- Cloudinary stores optional meal photos with authenticated delivery. The API checks ownership before issuing a 60-second signed download link.
- Render hosts the Node.js backend at `/api`. Firebase Hosting and Firebase Authentication are retained. A scheduled Firebase Function generates and dispatches reminders from MongoDB. Firestore and Firebase Storage are not used.
- AI and optional USDA nutrition search credentials stay on the backend.

The migration starts with an empty MongoDB database and keeps the existing Firebase Auth project (`broget-health-ai`). Existing Auth users can keep signing in and complete fresh MongoDB profiles. Old Firestore records are not imported or deleted by this repository. Do not point old APKs at the new API contract; release the updated app after configuration and acceptance testing.

## Setup

1. Install Node.js 22 and Flutter 3.47.5 (Dart 3.13.4).
2. Run `npm ci` in `backend/` and `flutter pub get` at the repository root.
3. Copy `backend/migration.env.example` to ignored `backend/.env.migration.local`. Set MongoDB, Cloudinary and Firebase server configuration. Keep credentials in ignored local files or private Render variables; never supply them to Flutter or commit them.
4. Keep Email/Password authentication, existing Web/Android registrations and App Check in Firebase project `broget-health-ai`. Android package remains `com.broget.broget_ai`. Do not delete the Firebase project when clearing old test data.
5. Use `scripts/configure-firebase.ps1` to prepare ignored `config/production.local.json`. `API_BASE_URL` must be the Render HTTPS service URL followed by `/api`.

Use a MongoDB replica set or sharded cluster: a standalone MongoDB service does not support the transactions used for reports and deletion. Use distinct databases/environments for local testing, staging and production.

## Run and verify locally

From `backend/`:

```powershell
npm run check
npm test
npm run test:mongo
npm run db:check
# Explicitly create collections/validators/indexes in your configured database:
npm run db:init
# With APP_ENV=development and all required local service configuration:
npm run dev
```

`test:mongo` uses a pinned, disposable MongoDB 8.2.6 replica set; it never reads the cloud URI. A test binary downloads on first use. API tests use Firebase/Cloudinary/AI test doubles, and the storage tests run real MongoDB transactions. They do not prove real email delivery, device attestation or Cloudinary account configuration.

From the repository root:

```powershell
flutter analyze
flutter test
flutter run -d chrome --web-port 5173 --dart-define=API_BASE_URL=http://localhost:8787/api
```

The default Flutter development configuration uses the Firebase Auth emulator. Start it with `scripts/dev-emulators.ps1`, and configure the backend for the same emulator/project. MongoDB is separate; there is no Firestore emulator. For real Firebase in development, supply a private local Dart config and set `USE_EMULATORS=false`.

## Deployment and Android

See [Render setup](docs/RENDER.md) and [architecture](ARCHITECTURE.md). Use a Render **Node** service, root directory `backend`, build `npm ci --omit=dev`, start `npm start`, health path `/health`. Import runtime variables privately and retain the Firebase Admin SDK secret file. Build/deploy Flutter web to the existing Firebase Hosting site only after the updated backend is healthy.

Build a signed Android APK after supplying the existing Firebase app configuration and Render API URL:

```powershell
.\scripts\build.ps1 -Target apk -Config config/production.local.json
```

Keep the existing private Android signing key so users can install future updates. Never commit or share signing credentials.

## Behaviour and limits

- Registration requires at least 6 characters and rejects passwords made entirely of spaces. Names accept Unicode letters and spaces; digits and punctuation are rejected in the app and profile API. Required fields display a red asterisk and specific validation messages.
- Scan up to four photos of different items in one meal. Photos remain individually removable before analysis and are combined into one bounded image for analysis and optional private retention. Avoid duplicate views of the same portion.
- Photo estimates are reviewed and editable before saving. Optional photo retention is selected in the meal review; manual meals work without photos.
- Meals and daily summary changes commit atomically. Calendar reports preserve the user's reporting timezone.
- Assistant context uses bounded recent history and summaries, with owner-scoped date tools. AI changes require user confirmation.
- REST views refresh after successful mutations, when returning to the app and periodically while foregrounded. Data from an old signed-in account is discarded.
- Account deletion first locks writes, then a retryable worker deletes Cloudinary assets, MongoDB data and Firebase identity. A minimal deletion tombstone prevents stale tokens from recreating data. The UI reports deletion as requested, not immediate completion.
- Opt-in meal, water, movement, journal and weekly reminders are saved in MongoDB and sent through FCM to registered devices. See [push and administrator setup](docs/PUSH_ADMIN_SETUP.md) for permissions, deployment and delivery limits.
- Firebase, MongoDB, Cloudinary, Render and the AI provider have independent pricing and quotas. Migrating databases does not fix exhausted AI quota.

Never paste credentials into issues, commits or chat. Rotate credentials that were exposed in shared messages before production use.

Company source repository: [brogetweb/broget-health](https://github.com/brogetweb/broget-health).
