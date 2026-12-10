-- Per-agent UI language for the CSR Workbench (Crestline_partner_core).
-- 'en' = English (default), 'es' = Spanish. Agents change it on /profile;
-- admins can set it when creating or editing an agent.
-- Safe to re-run.

alter table public.agents
  add column if not exists preferred_language text not null default 'en';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'agents_preferred_language_check'
      and conrelid = 'public.agents'::regclass
  ) then
    alter table public.agents
      add constraint agents_preferred_language_check
      check (preferred_language in ('en', 'es'));
  end if;
end $$;
