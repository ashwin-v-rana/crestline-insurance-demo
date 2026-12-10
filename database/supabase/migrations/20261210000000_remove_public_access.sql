-- Remove all public (anon / authenticated) access to the demo tables.
--
-- The browser no longer talks to Supabase: the CSR Workbench reads data
-- through its own logged-in /api routes using the service_role key, and the
-- Talkdesk AI agents use the Supabase MCP connection. Nothing legitimate uses
-- the anon key, which until now could read every customer's details without
-- signing in (anon_read_* policies, `using (true)`).
--
-- service_role bypasses RLS and keeps its grants, so the app is unaffected.
-- Safe to re-run.

-- 1. Drop the open read policies.
drop policy if exists anon_read_customers        on public.customers;
drop policy if exists anon_read_policies         on public.policies;
drop policy if exists anon_read_vehicles         on public.vehicles;
drop policy if exists anon_read_drivers          on public.drivers;
drop policy if exists anon_read_claims           on public.claims;
drop policy if exists anon_read_billing_accounts on public.billing_accounts;
drop policy if exists anon_read_payment_methods  on public.payment_methods;
drop policy if exists anon_read_payments         on public.payments;
drop policy if exists anon_read_quotes           on public.quotes;
drop policy if exists anon_read_auth_events      on public.auth_events;

-- 2. Keep RLS on everywhere (no policies = deny for anon/authenticated),
--    including agents (password hashes).
alter table public.agents           enable row level security;
alter table public.customers        enable row level security;
alter table public.policies         enable row level security;
alter table public.vehicles         enable row level security;
alter table public.drivers          enable row level security;
alter table public.claims           enable row level security;
alter table public.billing_accounts enable row level security;
alter table public.payment_methods  enable row level security;
alter table public.payments         enable row level security;
alter table public.quotes           enable row level security;
alter table public.auth_events      enable row level security;

-- 3. Belt and braces: take the table privileges away too, so a policy added
--    by mistake later still can't expose data to the public key.
revoke all on all tables    in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all functions in schema public from anon, authenticated;

-- 4. Tables, sequences and functions created later in public don't
--    get public access automatically either.
alter default privileges for role postgres in schema public revoke all on tables    from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on functions from anon, authenticated;

-- Check: every row below should show anon_select = false.
select c.relname as table_name,
       c.relrowsecurity as rls_on,
       has_table_privilege('anon', c.oid, 'select') as anon_select
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r'
order by 1;
