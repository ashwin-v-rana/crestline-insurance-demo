-- API keys that let a partner's own AI agent call the Crestline MCP endpoint
-- (Crestline_partner_core: /api/mcp) for ONE tenant.
--
-- How it works: the partner sends `Authorization: Bearer <key>`. The app
-- hashes the key (sha256), looks the hash up here, and takes tenant_id from
-- the matching row: never from the request. Every MCP tool then reads only
-- that tenant's rows, through the app's own server-side Supabase key. The
-- partner never gets a Supabase key.
--
-- Only the hash is stored. The full key is shown once, when it is minted
-- (`npm run mcp:key-create` in Crestline_partner_core). key_prefix is the
-- non-secret start of the key, so people can tell keys apart in a list.
-- Revoke a key by setting revoked_at (`npm run mcp:key-revoke`); it stops
-- working on the next request.
--
-- Server-only table: RLS on, no policies, nothing granted to anon or
-- authenticated. Safe to re-run.

create table if not exists public.tenant_api_keys (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants(id) on delete cascade,
  label         text not null check (length(label) between 1 and 100),
  key_prefix    text not null,
  key_hash      text not null unique check (key_hash ~ '^[0-9a-f]{64}$'),
  scopes        text[] not null default array['read']::text[],
  created_at    timestamptz not null default now(),
  created_by    text,
  last_used_at  timestamptz,
  revoked_at    timestamptz
);

create index if not exists tenant_api_keys_tenant on public.tenant_api_keys (tenant_id);

alter table public.tenant_api_keys enable row level security;
revoke all on public.tenant_api_keys from anon, authenticated;

notify pgrst, 'reload schema';
