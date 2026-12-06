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
