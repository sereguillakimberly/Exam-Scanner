# Exam-Scanner

## Prepaid GCash scanning

Teachers can optionally use prepaid scanning at **₱1 per graded answer sheet**. Teachers can select **Use prepaid credits first** to deduct one credit for each graded sheet immediately, instead of using their monthly plan allowance. If that option is not selected, Starter accounts use their 20 free monthly sheets first and Pro accounts use their 500 monthly sheets first; prepaid credits are then used after the included allowance runs out.

To add prepaid credits, a teacher enters a whole-peso top-up amount, uploads the GCash receipt and reference number, and submits it for administrator review. Once approved, every peso adds one sheet credit. The administrator reviews these separately under **Prepaid top-up approvals**. Pending or rejected submissions do not add credits.

## Installable app (mobile and desktop)

Exam Scanner is published as a Progressive Web App (PWA). Open the HTTPS website in a supported browser and use **Install app** or the browser's **Install app / Add to Home screen** command.

- **Android:** Open the website in Chrome or Edge, then tap **Install app** or choose **Install app** from the browser menu.
- **iPhone/iPad:** Open the website in Safari, tap **Share**, then choose **Add to Home Screen**.
- **Windows:** Open the website in Chrome or Edge and choose **Install app** from the address bar or browser menu.
- **Mac:** Open the website in a supported Chromium browser and choose **Install app**. Safari users can use **Add to Dock** on supported macOS versions.

The app shell and core page are cached after the first successful visit. Sign-in, Google authentication, cloud sync, GCash receipt submission/approval, and other server-connected features still require an internet connection. Camera access requires the browser's secure HTTPS context and camera permission. To receive updates, reconnect to the internet and reopen the installed app.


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

## Teacher plans and manual GCash payments

- **Starter — free:** 20 graded answer sheets per billing period and up to 2 subjects.
- **Pro Teacher — ₱100 for 3 months (90 days):** 500 graded answer sheets per month, unlimited subjects, and the listed Pro classroom tools.
- Teachers sign in, pay ₱100 directly to the GCash number displayed in the app, then submit their GCash reference number and payment receipt.
- The administrator account `sereguillakimberly98@gmail.com` sets the GCash number and account name in the administrator panel, reviews receipts, and approves or rejects submissions.
- Approval immediately activates 90 days of Pro access and resets the teacher's monthly grading allowance to 500. A submitted receipt alone does not activate access.
- Receipt files are stored in a private Supabase Storage bucket. Payment submissions and administrator actions are protected by server-side PostgreSQL functions; teachers cannot approve payments or edit billing entitlements.
- The administrator dashboard also shows registered teacher totals, active/expired Pro counts, Starter accounts, pending GCash submissions, recorded payment revenue, and a searchable paginated teacher list with grading usage and subscription dates. Its data is returned by the administrator-only `admin_get_exam_scanner_overview` RPC.
- Renewals are manual. There is no automatic recurring GCash charge.

### Supabase setup (required)

1. Run `supabase/phase2.sql` if the private workspace tables are not already installed.
2. Run `supabase/billing.sql` if the billing tables and grading-credit function are not already installed.
3. Run `supabase/manual-gcash.sql` to create the private receipt bucket, payment submission records, administrator-only review functions, and GCash settings.
4. Run `supabase/admin-dashboard.sql` to add the administrator-only teacher and subscription overview RPC.
5. Confirm the administrator can sign in using the exact email `sereguillakimberly98@gmail.com`. In the app's Administrator · GCash payment approval section, enter the GCash number and account name and save them.
6. Test with a teacher account: submit a test receipt, verify it appears in the administrator panel, approve it, and confirm the teacher sees Pro Teacher · Active and a 500-sheet allowance.

The browser uses only the Supabase publishable key. Do not put a service-role key in the frontend or repository. The private receipt bucket is limited to the submitting teacher and the administrator.

### Owner complimentary access

The owner account `sereguillakimberly98@gmail.com` retains lifetime Pro feature access and unlimited grading. The secondary owner account `sereguillak@gmail.com` also retains owner privileges; the GCash subscription flow can be opened from its plan button, but owner-level grading access remains unlimited. When that exact authenticated Supabase email signs in, the app grants lifetime Pro feature access and unlimited grading without consuming Starter or Pro credits. The server-side `consume-exam-credit` function independently checks the authenticated Supabase user email and bypasses the monthly quota; the server-side checkout function rejects attempts to purchase a subscription for this account. This exception is tied to the authenticated email returned by Supabase, not a user-editable profile field. Keep access to the owner's email account secure.

