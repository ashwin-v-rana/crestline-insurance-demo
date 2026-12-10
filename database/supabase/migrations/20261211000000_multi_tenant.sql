-- Multi-tenancy: one database shared by several partners (tenants).
--
-- * tenants: one row per partner. The existing data becomes the default
--   tenant 'crestline'.
-- * agents get a home tenant and an is_platform_admin flag. Admins that exist
--   when this first runs become platform admins (can switch between tenants).
-- * Every customer-data table gets tenant_id. Links between rows include
--   tenant_id (composite foreign keys), so a policy / claim / payment can never
--   point at another tenant's customer. ON UPDATE CASCADE means changing a
--   customer's tenant_id moves everything hanging off them. The keys are
--   DEFERRABLE: run a move inside a transaction after
--   `set constraints all deferred`, because a claim (customer + policy) is
--   reached by two cascade paths and is briefly half-moved.
-- * Customer phone is unique per tenant (was: globally). Agent email and
--   policy / claim / quote numbers stay globally unique.
-- * Writers that don't know about tenants (Talkdesk AI SQL, IVR functions,
--   seed scripts) keep working: a trigger fills tenant_id from the parent row,
--   or the default tenant when there is no parent.
--
-- The app enforces "agents only see their own tenant" in its server queries
-- (service_role bypasses RLS); anon/authenticated have no access at all.
-- Safe to re-run.

-- ---------------------------------------------------------------------------
-- 1. tenants
-- ---------------------------------------------------------------------------
create table if not exists public.tenants (
  id         uuid primary key default gen_random_uuid(),
  slug       text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,40}$'),
  name       text not null,
  is_default boolean not null default false,
  created_at timestamptz not null default now()
);
create unique index if not exists tenants_one_default on public.tenants (is_default) where is_default;
alter table public.tenants enable row level security;
revoke all on public.tenants from anon, authenticated;

insert into public.tenants (slug, name, is_default)
values ('crestline', 'Crestline Insurance', true)
on conflict (slug) do nothing;

create or replace function public.default_tenant_id()
returns uuid language sql stable as $$
  select id from public.tenants where is_default
$$;

-- Fills NEW.tenant_id when a writer didn't set it:
--   tenant_fill(parent_table, parent_key, fk_column)  -> copy from the parent row
--   tenant_fill()                                      -> default tenant
create or replace function public.tenant_fill()
returns trigger language plpgsql as $$
declare
  v_fk uuid;
begin
  if new.tenant_id is not null then
    return new;
  end if;
  if tg_nargs = 3 then
    v_fk := (to_jsonb(new) ->> tg_argv[2])::uuid;
    if v_fk is not null then
      execute format('select tenant_id from public.%I where %I = $1', tg_argv[0], tg_argv[1])
        into new.tenant_id using v_fk;
    end if;
  end if;
  if new.tenant_id is null then
    new.tenant_id := public.default_tenant_id();
  end if;
  return new;
end $$;

-- Functions are executable by PUBLIC by default; keep these off the public API.
revoke execute on function public.default_tenant_id() from public, anon, authenticated;
revoke execute on function public.tenant_fill() from public, anon, authenticated;
grant execute on function public.default_tenant_id() to service_role;

-- ---------------------------------------------------------------------------
-- 2. agents
-- ---------------------------------------------------------------------------
alter table public.agents add column if not exists tenant_id uuid references public.tenants(id);

do $$
begin
  -- First run only: existing admins become platform admins.
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'agents' and column_name = 'is_platform_admin') then
    alter table public.agents add column is_platform_admin boolean not null default false;
    update public.agents set is_platform_admin = true where role = 'admin';
  end if;
end $$;

update public.agents set tenant_id = public.default_tenant_id() where tenant_id is null;
alter table public.agents alter column tenant_id set not null;
create index if not exists agents_tenant_idx on public.agents (tenant_id);

drop trigger if exists agents_tenant_fill on public.agents;
create trigger agents_tenant_fill before insert on public.agents
  for each row execute function public.tenant_fill();

-- ---------------------------------------------------------------------------
-- 3. add tenant_id columns (nullable for now)
-- ---------------------------------------------------------------------------
alter table public.customers        add column if not exists tenant_id uuid references public.tenants(id);
alter table public.policies         add column if not exists tenant_id uuid;
alter table public.vehicles         add column if not exists tenant_id uuid;
alter table public.drivers          add column if not exists tenant_id uuid;
alter table public.claims           add column if not exists tenant_id uuid;
alter table public.billing_accounts add column if not exists tenant_id uuid;
alter table public.payment_methods  add column if not exists tenant_id uuid;
alter table public.payments         add column if not exists tenant_id uuid;
alter table public.auth_events      add column if not exists tenant_id uuid references public.tenants(id);
alter table public.quotes           add column if not exists tenant_id uuid references public.tenants(id);

do $$
begin
  if to_regclass('public.customer_contact_phones') is not null then
    alter table public.customer_contact_phones add column if not exists tenant_id uuid;
  end if;
  if to_regclass('public.ivr_sessions') is not null then
    alter table public.ivr_sessions add column if not exists tenant_id uuid references public.tenants(id);
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4. backfill: everything belongs to the default tenant (via its customer)
-- ---------------------------------------------------------------------------
update public.customers set tenant_id = public.default_tenant_id() where tenant_id is null;

update public.policies p         set tenant_id = c.tenant_id from public.customers c        where p.tenant_id is null and c.cid = p.customer_id;
update public.vehicles v         set tenant_id = p.tenant_id from public.policies p         where v.tenant_id is null and p.id  = v.policy_id;
update public.drivers d          set tenant_id = p.tenant_id from public.policies p         where d.tenant_id is null and p.id  = d.policy_id;
update public.claims cl          set tenant_id = c.tenant_id from public.customers c        where cl.tenant_id is null and c.cid = cl.customer_id;
update public.billing_accounts b set tenant_id = c.tenant_id from public.customers c        where b.tenant_id is null and c.cid = b.customer_id;
update public.payment_methods m  set tenant_id = c.tenant_id from public.customers c        where m.tenant_id is null and c.cid = m.customer_id;
update public.payments pa        set tenant_id = b.tenant_id from public.billing_accounts b  where pa.tenant_id is null and b.id = pa.billing_account_id;
update public.auth_events e      set tenant_id = c.tenant_id from public.customers c        where e.tenant_id is null and c.cid = e.customer_id;
update public.auth_events        set tenant_id = public.default_tenant_id() where tenant_id is null;
update public.quotes             set tenant_id = public.default_tenant_id() where tenant_id is null;

do $$
begin
  if to_regclass('public.customer_contact_phones') is not null then
    update public.customer_contact_phones p set tenant_id = c.tenant_id
      from public.customers c where p.tenant_id is null and c.cid = p.customer_id;
  end if;
  if to_regclass('public.ivr_sessions') is not null then
    update public.ivr_sessions s set tenant_id = c.tenant_id
      from public.customers c where s.tenant_id is null and c.cid = s.customer_id;
    update public.ivr_sessions set tenant_id = public.default_tenant_id() where tenant_id is null;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 5. replace foreign keys with tenant-aware (composite) ones
-- ---------------------------------------------------------------------------
-- 5a. drop old and (on re-run) new foreign keys first
alter table public.policies         drop constraint if exists policies_customer_id_fkey,
                                    drop constraint if exists policies_customer_tenant_fkey;
alter table public.vehicles         drop constraint if exists vehicles_policy_id_fkey,
                                    drop constraint if exists vehicles_policy_tenant_fkey;
alter table public.drivers          drop constraint if exists drivers_policy_id_fkey,
                                    drop constraint if exists drivers_policy_tenant_fkey,
                                    drop constraint if exists drivers_primary_vehicle_id_fkey,
                                    drop constraint if exists drivers_primary_vehicle_tenant_fkey;
alter table public.claims           drop constraint if exists claims_customer_id_fkey,
                                    drop constraint if exists claims_customer_tenant_fkey,
                                    drop constraint if exists claims_policy_id_fkey,
                                    drop constraint if exists claims_policy_tenant_fkey,
                                    drop constraint if exists claims_vehicle_id_fkey,
                                    drop constraint if exists claims_vehicle_tenant_fkey;
alter table public.billing_accounts drop constraint if exists billing_accounts_customer_id_fkey,
                                    drop constraint if exists billing_accounts_customer_tenant_fkey;
alter table public.payment_methods  drop constraint if exists payment_methods_customer_id_fkey,
                                    drop constraint if exists payment_methods_customer_tenant_fkey;
alter table public.payments         drop constraint if exists payments_billing_account_id_fkey,
                                    drop constraint if exists payments_billing_account_tenant_fkey,
                                    drop constraint if exists payments_payment_method_id_fkey,
                                    drop constraint if exists payments_payment_method_tenant_fkey;
alter table public.auth_events      drop constraint if exists auth_events_customer_id_fkey,
                                    drop constraint if exists auth_events_customer_tenant_fkey;

do $$
begin
  if to_regclass('public.customer_contact_phones') is not null then
    alter table public.customer_contact_phones
      drop constraint if exists customer_contact_phones_customer_id_fkey,
      drop constraint if exists customer_contact_phones_customer_tenant_fkey;
  end if;
  if to_regclass('public.ivr_sessions') is not null then
    alter table public.ivr_sessions
      drop constraint if exists ivr_sessions_customer_id_fkey,
      drop constraint if exists ivr_sessions_customer_tenant_fkey,
      drop constraint if exists ivr_sessions_matched_policy_id_fkey,
      drop constraint if exists ivr_sessions_matched_policy_tenant_fkey,
      drop constraint if exists ivr_sessions_matched_claim_id_fkey,
      drop constraint if exists ivr_sessions_matched_claim_tenant_fkey;
  end if;
end $$;

-- 5b. (id, tenant_id) keys on parent tables, for the composite foreign keys
alter table public.customers        drop constraint if exists customers_cid_tenant_key;
alter table public.policies         drop constraint if exists policies_id_tenant_key;
alter table public.vehicles         drop constraint if exists vehicles_id_tenant_key;
alter table public.claims           drop constraint if exists claims_id_tenant_key;
alter table public.billing_accounts drop constraint if exists billing_accounts_id_tenant_key;
alter table public.payment_methods  drop constraint if exists payment_methods_id_tenant_key;

alter table public.customers        add constraint customers_cid_tenant_key        unique (cid, tenant_id);
alter table public.policies         add constraint policies_id_tenant_key          unique (id, tenant_id);
alter table public.vehicles         add constraint vehicles_id_tenant_key          unique (id, tenant_id);
alter table public.claims           add constraint claims_id_tenant_key            unique (id, tenant_id);
alter table public.billing_accounts add constraint billing_accounts_id_tenant_key  unique (id, tenant_id);
alter table public.payment_methods  add constraint payment_methods_id_tenant_key   unique (id, tenant_id);

-- 5c. composite foreign keys (same delete behaviour as before; updates cascade)
alter table public.policies add constraint policies_customer_tenant_fkey
  foreign key (customer_id, tenant_id) references public.customers (cid, tenant_id) on delete cascade on update cascade deferrable;

alter table public.vehicles add constraint vehicles_policy_tenant_fkey
  foreign key (policy_id, tenant_id) references public.policies (id, tenant_id) on delete cascade on update cascade deferrable;

alter table public.drivers add constraint drivers_policy_tenant_fkey
  foreign key (policy_id, tenant_id) references public.policies (id, tenant_id) on delete cascade on update cascade deferrable;
alter table public.drivers add constraint drivers_primary_vehicle_tenant_fkey
  foreign key (primary_vehicle_id, tenant_id) references public.vehicles (id, tenant_id) on update cascade deferrable;

alter table public.claims add constraint claims_customer_tenant_fkey
  foreign key (customer_id, tenant_id) references public.customers (cid, tenant_id) on delete cascade on update cascade deferrable;
alter table public.claims add constraint claims_policy_tenant_fkey
  foreign key (policy_id, tenant_id) references public.policies (id, tenant_id) on delete cascade on update cascade deferrable;
alter table public.claims add constraint claims_vehicle_tenant_fkey
  foreign key (vehicle_id, tenant_id) references public.vehicles (id, tenant_id) on update cascade deferrable;

alter table public.billing_accounts add constraint billing_accounts_customer_tenant_fkey
  foreign key (customer_id, tenant_id) references public.customers (cid, tenant_id) on delete cascade on update cascade deferrable;

alter table public.payment_methods add constraint payment_methods_customer_tenant_fkey
  foreign key (customer_id, tenant_id) references public.customers (cid, tenant_id) on delete cascade on update cascade deferrable;

alter table public.payments add constraint payments_billing_account_tenant_fkey
  foreign key (billing_account_id, tenant_id) references public.billing_accounts (id, tenant_id) on delete cascade on update cascade deferrable;
alter table public.payments add constraint payments_payment_method_tenant_fkey
  foreign key (payment_method_id, tenant_id) references public.payment_methods (id, tenant_id) on update cascade deferrable;

-- auth_events keep their row (and tenant) when the customer is deleted.
alter table public.auth_events add constraint auth_events_customer_tenant_fkey
  foreign key (customer_id, tenant_id) references public.customers (cid, tenant_id)
  on delete set null (customer_id) on update cascade deferrable;

do $$
begin
  if to_regclass('public.customer_contact_phones') is not null then
    alter table public.customer_contact_phones add constraint customer_contact_phones_customer_tenant_fkey
      foreign key (customer_id, tenant_id) references public.customers (cid, tenant_id) on delete cascade on update cascade deferrable;
  end if;
  if to_regclass('public.ivr_sessions') is not null then
    alter table public.ivr_sessions add constraint ivr_sessions_customer_tenant_fkey
      foreign key (customer_id, tenant_id) references public.customers (cid, tenant_id) on delete cascade on update cascade deferrable;
    alter table public.ivr_sessions add constraint ivr_sessions_matched_policy_tenant_fkey
      foreign key (matched_policy_id, tenant_id) references public.policies (id, tenant_id)
      on delete set null (matched_policy_id) on update cascade deferrable;
    alter table public.ivr_sessions add constraint ivr_sessions_matched_claim_tenant_fkey
      foreign key (matched_claim_id, tenant_id) references public.claims (id, tenant_id)
      on delete set null (matched_claim_id) on update cascade deferrable;
  end if;
end $$;

-- tenant_id on child tables must name a real tenant (customers/auth_events/
-- quotes/ivr_sessions reference tenants directly; the rest via their parent).

-- ---------------------------------------------------------------------------
-- 6. NOT NULL, per-tenant phone uniqueness, indexes
-- ---------------------------------------------------------------------------
alter table public.customers        alter column tenant_id set not null;
alter table public.policies         alter column tenant_id set not null;
alter table public.vehicles         alter column tenant_id set not null;
alter table public.drivers          alter column tenant_id set not null;
alter table public.claims           alter column tenant_id set not null;
alter table public.billing_accounts alter column tenant_id set not null;
alter table public.payment_methods  alter column tenant_id set not null;
alter table public.payments         alter column tenant_id set not null;
alter table public.auth_events      alter column tenant_id set not null;
alter table public.quotes           alter column tenant_id set not null;

do $$
begin
  if to_regclass('public.customer_contact_phones') is not null then
    alter table public.customer_contact_phones alter column tenant_id set not null;
  end if;
  if to_regclass('public.ivr_sessions') is not null then
    alter table public.ivr_sessions alter column tenant_id set not null;
  end if;
end $$;

alter table public.customers drop constraint if exists customers_phone_key;
alter table public.customers drop constraint if exists customers_tenant_phone_key;
alter table public.customers add constraint customers_tenant_phone_key unique (tenant_id, phone);

create index if not exists customers_tenant_idx        on public.customers (tenant_id);
create index if not exists policies_tenant_idx         on public.policies (tenant_id);
create index if not exists vehicles_tenant_idx         on public.vehicles (tenant_id);
create index if not exists drivers_tenant_idx          on public.drivers (tenant_id);
create index if not exists claims_tenant_idx           on public.claims (tenant_id);
create index if not exists billing_accounts_tenant_idx on public.billing_accounts (tenant_id);
create index if not exists payment_methods_tenant_idx  on public.payment_methods (tenant_id);
create index if not exists payments_tenant_idx         on public.payments (tenant_id);
create index if not exists auth_events_tenant_idx      on public.auth_events (tenant_id, created_at desc);
create index if not exists quotes_tenant_idx           on public.quotes (tenant_id);

-- ---------------------------------------------------------------------------
-- 7. fill tenant_id automatically for writers that don't set it
-- ---------------------------------------------------------------------------
drop trigger if exists customers_tenant_fill        on public.customers;
drop trigger if exists policies_tenant_fill         on public.policies;
drop trigger if exists vehicles_tenant_fill         on public.vehicles;
drop trigger if exists drivers_tenant_fill          on public.drivers;
drop trigger if exists claims_tenant_fill           on public.claims;
drop trigger if exists billing_accounts_tenant_fill on public.billing_accounts;
drop trigger if exists payment_methods_tenant_fill  on public.payment_methods;
drop trigger if exists payments_tenant_fill         on public.payments;
drop trigger if exists auth_events_tenant_fill      on public.auth_events;
drop trigger if exists quotes_tenant_fill           on public.quotes;

create trigger customers_tenant_fill        before insert on public.customers        for each row execute function public.tenant_fill();
create trigger policies_tenant_fill         before insert on public.policies         for each row execute function public.tenant_fill('customers', 'cid', 'customer_id');
create trigger vehicles_tenant_fill         before insert on public.vehicles         for each row execute function public.tenant_fill('policies', 'id', 'policy_id');
create trigger drivers_tenant_fill          before insert on public.drivers          for each row execute function public.tenant_fill('policies', 'id', 'policy_id');
create trigger claims_tenant_fill           before insert on public.claims           for each row execute function public.tenant_fill('customers', 'cid', 'customer_id');
create trigger billing_accounts_tenant_fill before insert on public.billing_accounts for each row execute function public.tenant_fill('customers', 'cid', 'customer_id');
create trigger payment_methods_tenant_fill  before insert on public.payment_methods  for each row execute function public.tenant_fill('customers', 'cid', 'customer_id');
create trigger payments_tenant_fill         before insert on public.payments         for each row execute function public.tenant_fill('billing_accounts', 'id', 'billing_account_id');
create trigger auth_events_tenant_fill      before insert on public.auth_events      for each row execute function public.tenant_fill('customers', 'cid', 'customer_id');
create trigger quotes_tenant_fill           before insert on public.quotes           for each row execute function public.tenant_fill();

do $$
begin
  if to_regclass('public.customer_contact_phones') is not null then
    drop trigger if exists customer_contact_phones_tenant_fill on public.customer_contact_phones;
    create trigger customer_contact_phones_tenant_fill before insert on public.customer_contact_phones
      for each row execute function public.tenant_fill('customers', 'cid', 'customer_id');
  end if;
  if to_regclass('public.ivr_sessions') is not null then
    drop trigger if exists ivr_sessions_tenant_fill on public.ivr_sessions;
    create trigger ivr_sessions_tenant_fill before insert on public.ivr_sessions
      for each row execute function public.tenant_fill('customers', 'cid', 'customer_id');
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Check: every row should show rows_without_tenant = 0.
-- ---------------------------------------------------------------------------
select 'customers' as table_name, count(*) filter (where tenant_id is null) as rows_without_tenant, count(distinct tenant_id) as tenants from public.customers
union all select 'policies',         count(*) filter (where tenant_id is null), count(distinct tenant_id) from public.policies
union all select 'claims',           count(*) filter (where tenant_id is null), count(distinct tenant_id) from public.claims
union all select 'payments',         count(*) filter (where tenant_id is null), count(distinct tenant_id) from public.payments
union all select 'auth_events',      count(*) filter (where tenant_id is null), count(distinct tenant_id) from public.auth_events
union all select 'agents',           count(*) filter (where tenant_id is null), count(distinct tenant_id) from public.agents;
