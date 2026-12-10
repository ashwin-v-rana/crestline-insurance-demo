# Crestline Insurance — Talkdesk Multi-Agent Demo

A partner-recreatable reference deployment showing how a property &
casualty insurance carrier can use Talkdesk's Multi-Agent AI to
automate self-service across voice and chat, with a CSR workbench
giving human agents full context when conversations escalate.

This is the **entry point** for Talkdesk partners building joint
customer demos. The Talkdesk AI agent system and the Supabase
database it talks to are bundled here as subdirs — clone this repo
once and you have everything needed to showcase the agentic AI
capabilities. The CSR Workbench and marketing site are separate
optional repos with Crestline-specific branding that partners can
swap for their own carrier.

## Try it live

**[crestline-partner-core.vercel.app](https://crestline-partner-core.vercel.app/)**

Demo logins:

| Email | Role | Password | Must change? |
|---|---|---|---|
| `admin@crestline.com` | Admin | `CrestlineAdmin123!` | Yes |
| `alice@crestline.com` | CSR | `DemoPass123!` | No |
| `bob@crestline.com` | CSR | `DemoPass123!` | No |
| `carol@crestline.com` | CSR | `DemoPass123!` | No |
| `dave@crestline.com` | CSR | `DemoPass123!` | No |
| `erin@crestline.com` | Supervisor | `DemoPass123!` | No |

The admin account is the bootstrap for managing agents via the GUI
(`/admin/agents` in the CSR Workbench). Log in, change the password,
then create additional agents from the UI.

## What's in this repo

The reusable Talkdesk AI demo guts, as two subdirs:

| Subdir | Contents |
|---|---|
| [`database/`](./database) | Supabase migrations + seed data. 11 tables (10 demo + agents), ~250 hand-crafted demo rows. See [`database/README.md`](./database/README.md). |
| [`talkdesk/`](./talkdesk) | Talkdesk AI Agent system + 3 Studio flows (Voice / Chat / Send SMS). Includes [`MASTER_DESIGN.md`](./talkdesk/MASTER_DESIGN.md) — the full agent architecture spec. See [`talkdesk/README.md`](./talkdesk/README.md). |

## Optional companion repos

These contain Crestline-specific branding. Partners who only want to
showcase the Talkdesk AI capabilities against their own carrier can
skip these and bring their own UI / marketing site.

| Repo | Purpose |
|---|---|
| [`Crestline_partner_core`](https://github.com/ashishaidemos022/Crestline_partner_core) | Next.js 15 CSR Workbench: agent login, customer lookup, policy/claims views. Reads from Supabase. |
| [`Crestline_Partners`](https://github.com/ashishaidemos022/Crestline_Partners) | Static marketing site (carrier branding). |

## Architecture

```
                     Customer (voice or chat)
                                │
                                ▼
                ┌──────────────────────────────┐
                │  Talkdesk Studio Flow        │  on escalation:
                │  (Voice Gold / Chat Gold)    ├─────────────┐
                └──────────────┬───────────────┘             │
                               ▼                             ▼
                ┌──────────────────────────────┐    ┌──────────────┐
                │  Talkdesk AI Agent System    │    │ Live human   │
                │  (Crestline_Insurance)       │    │ CSR via ring │
                │                              │    │ group        │
                │  Orchestrator → 7 sub-agents │    │ "agents"     │
                └──┬─────────┬─────────┬───────┘    └──────┬───────┘
                   │         │         │                   │
              SMS OTP   SQL queries   Email                │ uses
              via Send  via Supabase  confirmations        │
              SMS Gold  MCP           via n8n MCP          │
                   │         │         │                   ▼
                   ▼         ▼         ▼          ┌──────────────────┐
            ┌──────────┐ ┌────────┐ ┌──────────┐  │ Core CSR         │
            │ Twilio   │ │Supabase│ │ n8n      │  │ Workbench        │
            │ (SMS)    │ │Postgres│ │ workflow │  │ (Next.js +       │
            └──────────┘ └────┬───┘ └──────────┘  │  Vercel)         │
                              │                   └────────┬─────────┘
                              │ anon-key reads             │ login
                              └────────────────────────────┘
```

The eight Talkdesk agents deployed today:

1. **Crestline Orchestrator** — supervises, routes, relays sub-agent
   messages verbatim. Zero business logic.
2. **Auth Agent** — phone-based identity verification via 6-digit SMS
   OTP.
3. **Policy Agent** — mailing-address updates only.
4. **Vehicle Agent** — add / remove vehicles on the active Auto policy.
5. **Drivers Agent** — add / remove drivers on the active Auto policy.
6. **Claims Agent** — Auto FNOL (first notice of loss) only.
7. **Claims Knowledge Agent** — read-only claim status, deductible /
   coverage Q&A, general insurance KB lookups.
8. **Escalation Agent** — stub that warm-transfers billing and quote
   intents to a human.

For the full target architecture (including agents not yet built), see
[`talkdesk/MASTER_DESIGN.md`](./talkdesk/MASTER_DESIGN.md).

## What you'll need

- A **Supabase** account (free tier is fine for the demo).
- A **Talkdesk** tenant with AI Agent Platform + Studio access.
- A **Vercel** account, _only if_ you're also deploying the optional
  Crestline CSR Workbench.
- An **SMS-capable DID** provisioned in your Talkdesk tenant for OTP
  delivery.
- An **n8n** instance _(optional)_ if you want the email-confirmation
  flow. Skip if you remove the email steps from the agent prompts.

## Setup order

The pieces have dependencies on each other — set them up in this
order. Detailed steps live in each subdir's README.

1. **Provision your database** — [`database/`](./database)
   - Create a fresh Supabase project.
   - Apply migrations via Supabase Studio SQL Editor in filename
     order.
   - Run `supabase/seed.sql` for demo personas (~250 rows).
   - Run `npm run seed:agents` to seed the 6 demo agents (1 admin + 4 CSRs + 1 supervisor).
2. **Set up Talkdesk tenant primitives** — [`talkdesk/`](./talkdesk)
   - Create MCP server connections (Supabase, n8n if used).
   - Create a ring group named `agents`.
   - Create the "Add + if needed" Talkdesk function.
   - Provision an SMS-capable DID.
3. **Import the 4 JSON files** — [`talkdesk/`](./talkdesk)
   - In order: Send SMS Gold → AI Agent system → Voice Gold → Chat
     Gold.
   - Re-bind connection IDs and capture endpoint UUIDs as you go.
4. **(Optional) Deploy the CSR Workbench** —
   [`Crestline_partner_core`](https://github.com/ashishaidemos022/Crestline_partner_core)
   - Set the three required Vercel env vars
     (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `JWT_SECRET`).
     The browser never talks to Supabase; all data goes through the
     app's own logged-in API routes, so no Supabase key is public.
   - Deploy. Log in as `admin@crestline.com` (change password on
     first login), then use the **Agents** page to manage accounts.
     Or log in with any demo CSR account to verify the workbench.
5. **Test end-to-end** — call your Talkdesk inbound number, verify the
   agent answers, walks through OTP, and can update an address or
   file an FNOL against your Supabase project.

For the optional carrier marketing site, see
[`Crestline_Partners`](https://github.com/ashishaidemos022/Crestline_Partners)
— it's a static site with no dependencies on the rest of the demo.

## Help & contributing

Each subdir's README is the source of truth for its own setup steps.
If something is unclear or broken, open an issue on this repo. Pull
requests welcome.

This is a demo — optimize for partner ease-of-setup over production
hardening. Don't be surprised by hardcoded demo data (e.g., a fixed
adjuster on every claim) or simplifications called out in
[`talkdesk/MASTER_DESIGN.md`](./talkdesk/MASTER_DESIGN.md).
