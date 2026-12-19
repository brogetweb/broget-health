# Push reminders and super-admin setup

## Deployment

1. Deploy the matching company repository commit to Render before publishing the client. Keep the existing server credentials and Firebase Admin secret file. Root: `backend`; build: `npm ci --omit=dev`; start: `npm start`; health: `/health`.
2. Create Firebase Secret Manager secret `HEALTH_MONGODB_URI` with the production MongoDB URI. Never put it in Flutter or Git. `HEALTH_MONGODB_DATABASE` defaults to `health_broget`. Configure appropriate MongoDB network access for the Function without exposing credentials.
3. Enable Blaze and the required Functions, Cloud Run, Scheduler, Artifact Registry, Secret Manager and FCM APIs. Deploy `firebase deploy --only functions:health-broget:healthReminders --project broget-health-ai` using an authorized owner. The runtime service account needs FCM send permission. Configure Artifact Registry cleanup and billing alerts. These services have separate charges; Blaze does not guarantee free operation.
4. In Firebase **Project settings → Cloud Messaging → Web configuration → Web Push certificates**, generate/copy the public VAPID key. Set `FCM_VAPID_KEY` in ignored `config/production.local.json`. Never supply a private key or service-account JSON here.
5. Build Flutter web with production configuration, run `node scripts/prepare-web.mjs`, then deploy Hosting. Build Android with the existing signing key; Android 13+ requires notification permission.
6. Observe deployment status. Functional browser/device acceptance is separate and requires explicit authorization while testing is paused.

## Enable reminders

- In **Settings**, enable personalized notifications, press **Enable device notifications**, and allow the OS/browser permission on each device.
- Choose breakfast, lunch, dinner and optional snacks, their hours and reminder delay.
- Enable water reminders, choose a goal and interval, and record drinks from **Water**. Follow any clinician-directed fluid limits. The water goal is user-selected rather than prescribed from a weight goal.
- Optionally enable movement, evening journal review and Monday report reminders. Set quiet hours and the daily reminder limit. Save preferences.
- Open **Reminders** for saved history. Opening or completing a reminder does not create a food/water entry.

Meal reminders check whether that meal type is recorded for the day and use the profile goal in their wording. Missing records do not prove that someone has not eaten. Water reminders check logged totals and the interval since the last drink. Times follow the journal reporting timezone, or the registered device timezone before a journal timezone exists.

FCM sends generic OS text; detailed content stays behind authenticated inbox access. Foreground users see a banner. Background/terminated Android apps can receive notifications after opening the app and granting permission. Android force-stop requires reopening the app. Closed browser delivery depends on browser/OS background support. Internet, power settings and permissions affect delivery; FCM acceptance is not proof of display.

The scheduled Function runs every five minutes independently of sleeping Render instances. Each invocation processes at most 500 opted-in users with a persistent cursor and 200 pending notifications, targeting at most ten devices per account. Reminders have bounded due windows, expiration and retry limits. Monitor runtime/backlog and scale deliberately. This is not an emergency or exact-time alert service; retries and service failures can delay or duplicate delivery.

## First super-admin

1. Register an operator account and verify its email in the existing Firebase project. Explicitly choose the account that should receive administrator access.
2. With the private production server environment configured, run:

```powershell
cd backend
npm run admin:bootstrap -- --email YOUR_VERIFIED_ACCOUNT_EMAIL
```

3. Sign out and back in to refresh the Firebase claim. Open `https://broget-health-ai.web.app/admin`; `/admin/login` uses the same Firebase account.
4. The portal supports account lookup/pagination, creation and password-setup email, record review, profile-name updates, password resets, session revocation, disable/enable, queued permanent deletion, roles, targeted messages, notification status, audit history and global reminder pause.
5. Mutations require recent authentication and explicit confirmation. Google-only accounts reauthenticate with the same Google identity; password accounts enter their password. Administrators cannot disable/delete themselves or another enabled administrator; revoke the other role first. Password hashes, credentials and device tokens are never displayed.

Only the first administrator is bootstrapped through the CLI. Additional roles require an existing administrator. If claim assignment fails, retrying the same bootstrap account is permitted while no different administrator exists. Protect operator accounts and credentials; configure MFA and an audit retention policy. Audit records survive ordinary account deletion.
