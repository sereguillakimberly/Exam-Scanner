-- Rollback for Exam Scanner teacher/administrator roles and Phase 9 billing-summary RPC.
-- This does NOT delete auth.users, billing plans, payment orders, cloud workspaces, backups, or exam results.
-- Run only if supabase/accounts.sql and/or supabase/phase9.sql were previously applied.

drop function if exists public.get_exam_scanner_admin_billing_summary(uuid);
drop trigger if exists on_auth_user_exam_scanner_profile on auth.users;
drop function if exists public.sync_exam_scanner_profile();
drop function if exists public.is_exam_scanner_admin();
drop table if exists public.exam_scanner_profiles;
