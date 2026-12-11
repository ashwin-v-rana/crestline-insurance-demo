# crestline-database

Supabase schema migrations and synthetic seed data for the Crestline Insurance partner demo.

Each partner provisions their own Supabase project and applies these migrations to bring the schema and demo data up. The Crestline Core CSR app expects every table here to exist.

## Prereqs

- A Supabase project (SaaS — no local Docker required)
- Node 20+ and npm

## Apply schema

The migrations in `supabase/migrations/` are plain SQL. **Apply each one in filename order** via your Supabase project's SQL Editor:

1. Open your project at https://supabase.com/dashboard
2. Sidebar → **SQL Editor** → **New query**
3. For each migration (in order):
   - `20260426000000_agents.sql` — agents table for CSR auth
   - `20260426010000_agents_must_change_password.sql` — adds the force-password-change flag
   - `20260426020000_demo_schema.sql` — the 10 demo tables (customers, policies, vehicles, drivers, claims, billing_accounts, payment_methods, payments, quotes, auth_events) plus their RLS policies
   - `20261209000000_agents_preferred_language.sql` — adds each agent's UI language (`en` / `es`) for the CSR Workbench profile page
   - `20261210000000_remove_public_access.sql` — removes all public (anon key) access; the app reads data only through its own server. Afterwards run `npm run check:public-access` — every table should show "blocked".
   - `20261211000000_multi_tenant.sql` — multi-tenancy: adds `tenants` (your data becomes the default tenant, `crestline`), `tenant_id` on agents and every customer table, tenant-aware foreign keys, and per-tenant phone uniqueness. Admins that exist when it runs become **platform admins** (can switch between tenants). Add partners afterwards with `npm run tenant:create` / `npm run tenant:seed-demo` in the core repo.
   - `20261213000000_tenant_api_keys.sql` — per-tenant API keys for the core app's MCP endpoint (`/api/mcp`), so a partner's own AI agent can read its tenant's data without a Supabase key. Stores only key hashes; server-only. Create keys with `npm run mcp:key-create` in the core repo.
4. Paste each file's contents into the editor and click **Run**

## Seed demo data

After all migrations have been applied, load the demo data in two steps.

### Step 1: 10 demo tables (~250 hand-crafted rows)

In the Supabase SQL Editor, paste the contents of `supabase/seed.sql` and click **Run**. This populates `customers`, `policies`, `vehicles`, etc. with the canonical Crestline demo personas (Jennifer Martinez, Marcus Thompson, Sarah Chen, etc.) using stable UUIDs that match all internal docs and Talkdesk Studio flows.

### Step 2: agent accounts (CSR logins)

```bash
cp .env.example .env       # then fill in SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY
npm install
npm run seed:agents        # creates 6 demo agents (1 admin + 4 CSRs + 1 supervisor)
```

The service role key is in the Supabase dashboard → **Project Settings** → **API** → `service_role`. **Never commit `.env`** — it's gitignored.

### Demo agent credentials (after `npm run seed:agents`)

| Email | Name | Role | Password | Must change? |
|---|---|---|---|---|
| admin@crestline.com | Crestline Admin | admin | `CrestlineAdmin123!` | Yes |
| alice@crestline.com | Alice Anderson | csr | `DemoPass123!` | No |
| bob@crestline.com | Bob Bennett | csr | `DemoPass123!` | No |
| carol@crestline.com | Carol Chen | csr | `DemoPass123!` | No |
| dave@crestline.com | Dave Davis | csr | `DemoPass123!` | No |
| erin@crestline.com | Erin Evans | supervisor | `DemoPass123!` | No |

The **admin account** is the bootstrap for agent management. Log in,
change the password, then use the **Agents** page (`/admin/agents` in
the CSR Workbench) to create, edit, or remove agents via the GUI.

The demo CSR/supervisor accounts have `must_change_password = false` so
the canned "log in as alice" demo works without friction.

#### CLI alternatives (run from the `core/` repo)

To rotate a password (forces change on next login):

```bash
npm run admin:set-password alice@crestline.com NewPassword123
```

To create a new agent without the GUI:

```bash
npm run admin:create-agent priya@partner.com "Priya Shah" csr 'TempPass-9k2m'
```

## Repo layout

```
supabase/
  migrations/                # versioned SQL — apply in filename order
    20260426000000_agents.sql
    20260426010000_agents_must_change_password.sql
    20260426020000_demo_schema.sql
    20261209000000_agents_preferred_language.sql
    20261210000000_remove_public_access.sql
    20261211000000_multi_tenant.sql
  seed.sql                   # demo customer/policy/claim/etc. data (apply once after migrations)
seed/                        # TypeScript seed scripts (currently: agents)
  agents.ts
.env.example                 # template — copy to .env, never commit
```

## What partners get

After running everything above against a fresh Supabase project, partners have:

- **10 demo customers** spread across TX, NY (with one international phone) — covers the Auto / Home / Umbrella LOBs
- **17 policies** with realistic effective/expiration dates
- **15 vehicles**, **11 drivers**, **8 claims** (across various statuses), **9 billing accounts** (some past-due, some current with autopay), **10 payment methods**, **14 payments**
- **~150 auth events** — populates the Auth Activity dashboard with realistic OTP traffic
- **6 demo agents** (1 admin + 4 CSRs + 1 supervisor) they can log into the CSR app with — the admin account bootstraps GUI-based agent management
