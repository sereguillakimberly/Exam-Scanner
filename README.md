# Exam-Scanner
Choose a subject and exam, set the answer key, print four scanner-ready copies on one long bond paper, then cut and scan one copy at a time for instant scores. Review unclear marks before grading; scan images stay on your device.

## Accounts
Signup, email/password login, and sign-out use Supabase Auth from the browser. Enable the Email provider in the Supabase project's Authentication settings, and set its Site URL and allowed redirect URLs to the deployed HTTPS site (and any local development URL). Email confirmation behavior follows the project's Supabase settings.

The Supabase URL and publishable key are configured in `index.html` and `Kimscanner.html`; never put a `service_role` key in browser code. Scanner results, subjects, and answer keys remain in the current browser's local storage and do not sync between devices.
