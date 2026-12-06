# Exam-Scanner

Choose a subject and exam, set the answer key, print four scanner-ready copies on one long bond paper, then cut and scan one copy at a time for instant scores. Review unclear marks before grading; answer-sheet images are processed in the browser and are not uploaded.

## Accounts

Signup, email/password login, Google sign-in, password reset, and sign-out use Supabase Auth from the browser. Enable the Email provider and configure the deployed HTTPS URL in Supabase Authentication URL settings. The browser uses only the Supabase publishable key; never put a `service_role` key in frontend code.

## Phase 2 cloud storage

Phase 2 syncs each signed-in user's subjects, answer keys, student roster, and graded results to Supabase. Row Level Security policies restrict each account to its own workspace. Changes are automatically synced after a short delay, and the header also provides a manual Sync now action.

Before cloud sync can work, run [`supabase/phase2.sql`](supabase/phase2.sql) in the Supabase Dashboard > SQL Editor. The script creates:

- `exam_scanner_data`: one private workspace per authenticated user.
- `exam_scanner_backups`: automatic snapshots of the previous workspace when it is updated, retaining the latest 50 snapshots per user.
- `exam_scanner_audit`: records workspace creation and update timestamps.

After running the SQL, sign out and sign back in to initialize cloud sync. On first use, the current browser workspace is copied to the signed-in account if that account has no cloud workspace yet. If another account signs in on the same browser, that account's cloud workspace is loaded instead; browser data previously associated with a different account is not uploaded to it.

The app provides backup history and restore controls while signed in, plus a JSON download for an additional manual backup. Restoring a cloud snapshot saves the current cloud state as a new backup first.

Answer-sheet image files are never sent to Supabase. Before Phase 2 is configured, the app continues to work with local browser storage; cloud sync remains unavailable until the SQL setup is completed.

## Privacy and security

Do not share passwords, OAuth client secrets, or Supabase service-role keys. Keep the SQL policies enabled. Do not disable Row Level Security on the Phase 2 tables.

## Phase 3 intelligent assessment

Phase 3 adds a local assessment analytics workspace. Item analysis identifies frequently missed questions from saved wrong-answer records. Student progress groups results by roster student ID, student number, or student name and shows average, latest score, and a simple latest-versus-previous trend. The assessment assistant provides transparent, rule-based class insights and remedial activity suggestions based on saved scores and item patterns. These insights are calculated in the browser; they do not call an external AI model or infer lesson topics from question numbers. Older results without wrong-answer details are excluded from item-level analysis. No new database tables or API secrets are required; these features use the existing Phase 2 workspace and RLS protections.

## Teacher plans and GCash payments

The app includes these plan limits:

- **Starter — free:** 20 graded answer sheets per billing period and up to 2 subjects.
- **Pro Teacher — ₱299 per 30 days:** 500 graded answer sheets per paid period, unlimited subjects, and the listed Pro classroom tools.

Grading allowance is enforced by the server-side `consume-exam-credit` Edge Function and the atomic `consume_exam_scanner_credit` database function. A signed-in account is required to grade so the allowance is attached to the correct teacher. A paid Pro entitlement is granted only by the verified PayMongo webhook, never by the browser redirect. Pro access currently renews **manually**: the teacher pays again for the next 30-day period. This implementation does not claim to create an automatic recurring GCash mandate.

### Supabase setup (required)

1. Open the Supabase project SQL Editor and run `supabase/billing.sql`. Keep the existing Phase 2 SQL and its RLS policies; do not replace them.
2. Install the Supabase CLI, then run these commands from the repository root in PowerShell:

   ```powershell
   supabase login
   supabase link --project-ref nzafbgamjkazvutwmqyt
   supabase functions deploy create-checkout-session
   supabase functions deploy consume-exam-credit
   supabase functions deploy paymongo-webhook
   ```

3. In Supabase Dashboard > Project Settings > API, copy the **service_role secret** and the **publishable key**. Add them as Edge Function secrets; never put the service-role secret in GitHub or browser code.
4. In Supabase Dashboard > Edge Functions > Secrets (or with the CLI), set:

   ```powershell
   supabase secrets set SUPABASE_SERVICE_ROLE_KEY="YOUR_SERVICE_ROLE_SECRET" SUPABASE_ANON_KEY="YOUR_SUPABASE_PUBLISHABLE_KEY" PAYMONGO_SECRET_KEY="YOUR_PAYMONGO_TEST_SECRET" PAYMONGO_WEBHOOK_SECRET="YOUR_PAYMONGO_TEST_WEBHOOK_SECRET"
   ```

   Replace each placeholder locally. Do not send these values in chat, commit them, or put them in `.env` files inside this public repository.

### PayMongo setup (after the owner creates and verifies an account)

1. Complete PayMongo's business verification and obtain a **test-mode secret key** first.
2. Add the test secret as `PAYMONGO_SECRET_KEY` in Supabase Edge Function secrets.
3. In PayMongo Developer Tools > Webhooks, register this endpoint:

   `https://nzafbgamjkazvutwmqyt.supabase.co/functions/v1/paymongo-webhook`

4. Subscribe to `checkout_session.payment.paid`. Copy the webhook endpoint's **test-mode signing secret** into `PAYMONGO_WEBHOOK_SECRET`.
5. Test the full flow using PayMongo test mode. Confirm the webhook activates Pro and that the teacher's monthly quota changes to 500.
6. Only after the account is approved for live payments, replace both PayMongo secrets with the corresponding **live-mode** API and webhook secrets, register a separate live-mode webhook endpoint, and run a real low-value test.

PayMongo Hosted Checkout uses a server-created Checkout Session and confirms successful payment with the `checkout_session.payment.paid` webhook. The webhook validates PayMongo's HMAC signature, checks the expected PHP 299.00 order and teacher account, then uses an atomic database function to deduplicate the event and activate Pro.

**Payout note:** GCash is the customer's payment method at checkout; customer GCash payments first settle into the owner's PayMongo Wallet. The owner can then use an eligible, approved payout workflow to send funds to a registered bank account or e-wallet such as GCash. An unregistered Individual account may have a closed-loop wallet that cannot send money out. PayMongo's Philippines account rules effective November 27, 2026 also state that Individual accounts have a 30-day registration window; check current KYC/business registration requirements before relying on payouts. Choosing GCash at checkout does not automatically route funds to a personal GCash number.

### Billing implementation files

- `supabase/billing.sql`: billing tables, RLS, atomic monthly quota consumption, and idempotent Pro activation.
- `supabase/functions/create-checkout-session/index.ts`: authenticated server-side Checkout Session creation.
- `supabase/functions/paymongo-webhook/index.ts`: PayMongo signature verification and payment fulfillment.
- `supabase/functions/consume-exam-credit/index.ts`: authenticated server-side grading allowance.
- `supabase/config.toml`: disables JWT gateway verification only for the webhook; the function verifies the PayMongo signature itself.

Until the SQL is run, the Edge Functions are deployed, and the PayMongo secrets/webhook are configured, payment checkout will remain unavailable. Do not advertise live GCash payments before completing those setup and test steps.

### Owner complimentary access

The owner account `sereguillakimberly98@gmail.com` is excluded from paid subscriptions. When that exact authenticated Supabase email signs in, the app grants lifetime Pro feature access and unlimited grading without consuming Starter or Pro credits. The server-side `consume-exam-credit` function independently checks the authenticated Supabase user email and bypasses the monthly quota; the server-side checkout function rejects attempts to purchase a subscription for this account. This exception is tied to the authenticated email returned by Supabase, not a user-editable profile field. Keep access to the owner's email account secure.

## Teacher and administrator accounts

Run `supabase/accounts.sql` in the Supabase SQL Editor **after** `supabase/phase2.sql`. This creates a private account profile and role for every existing or newly registered user:

- New self-registered accounts receive the **Teacher** role by default.
- The owner account `sereguillakimberly98@gmail.com` is seeded as the primary **Administrator**.
- Only administrators can see the School accounts panel and invite users.
- Administrators can invite teachers. Only the owner can invite additional administrators or change administrator roles.
- Teachers can access only their own Exam Scanner workspace. The account directory does not grant administrators access to teachers' student records, answer keys, or results.
- The primary owner role is protected from role changes through the account-management endpoint.

### Deploy account management

From the repository root, run:

```powershell
npx.cmd supabase functions deploy manage-accounts
```

The function uses the existing Supabase Edge Function secrets `SUPABASE_SERVICE_ROLE_KEY` and `SUPABASE_ANON_KEY` (or `SUPABASE_PUBLISHABLE_KEY`). Never expose the service-role key in the browser or commit it to GitHub.

In Supabase Dashboard > Authentication > URL Configuration, ensure the site URL and redirect allow-list include:

`https://sereguillakimberly.github.io/Exam-Scanner/`

Email invitations depend on the Supabase Auth email provider and SMTP delivery being configured. Test by signing in with the owner account, inviting a teacher, opening the invitation email, and confirming the teacher can sign in. Then test that a teacher cannot open or call the administrator account-management endpoint.

The existing public signup and login flow remains in place; public signups are assigned the Teacher role by the database trigger. Google sign-in and password reset remain supported.

## Phase 9: Mobile PWA and owner billing overview

Phase 9 adds an installable Progressive Web App experience and a protected billing summary for administrators.

### Mobile installation

The GitHub Pages site includes:

- `manifest.webmanifest` with standalone app display and app metadata.
- `icon.svg` for supported PWA installation surfaces.
- `sw.js` to cache the application shell and provide an offline fallback page.
- An install button that uses the browser's native install prompt where available, plus installation instructions for browsers that do not expose that prompt.
- Online/offline connection status in the application header.

The service worker caches the **app shell only**. This is not full offline grading or offline cloud synchronization. Sign-in, Supabase services, invitations, checkout, cloud backup, and other network-dependent features require an internet connection. Third-party scripts and fonts are not guaranteed to be available offline. Test installation from the deployed HTTPS GitHub Pages site, not from a local `file://` URL.

On Android, use the browser's Install app / Add to Home Screen option if the install prompt is not shown. On iPhone, open the site in Safari, tap Share, and choose Add to Home Screen.

### Administrator billing overview

Run `supabase/phase9.sql` after `supabase/billing.sql` and `supabase/accounts.sql`. It adds a service-role-only RPC that verifies the caller's administrator profile and returns aggregate account counts, active Pro count, confirmed gross payment collections, and gross collections over the last 30 days. It does not expose individual teacher payment records or student data to the browser.

Deploy the updated account-management function:

```powershell
npx.cmd supabase functions deploy manage-accounts
```

The administrator School accounts panel displays these aggregate figures. Collections are gross payment amounts before PayMongo processing fees, taxes, refunds, or other adjustments; they are not net profit or a bank balance.

### Phase 9 files

- `manifest.webmanifest`: PWA metadata.
- `icon.svg`: app icon.
- `sw.js`: application-shell cache and offline fallback.
- `offline.html`: offline message.
- `supabase/phase9.sql`: protected administrator billing summary.
- `supabase/functions/manage-accounts/index.ts`: administrator-only billing summary action.
