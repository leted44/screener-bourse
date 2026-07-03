-- ============================================================
-- Stock Screener MVP — Supabase Schema
-- ============================================================
-- 4 tables: profiles, saved_filters, watchlist, portfolio
-- All tables protected by Row Level Security (RLS)
-- ============================================================

-- ------------------------------------------------------------
-- 1. PROFILES — extension de auth.users
-- ------------------------------------------------------------
create table if not exists public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  email         text unique not null,
  display_name  text,
  avatar_url    text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

alter table public.profiles enable row level security;

create policy "profiles_select_own"
  on public.profiles for select
  using (auth.uid() = id);

create policy "profiles_insert_own"
  on public.profiles for insert
  with check (auth.uid() = id);

create policy "profiles_update_own"
  on public.profiles for update
  using (auth.uid() = id);

-- Auto-create profile on signup
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  insert into public.profiles (id, email, display_name)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1))
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();


-- ------------------------------------------------------------
-- 2. SAVED_FILTERS — presets du screener
-- ------------------------------------------------------------
-- filters (jsonb) stocke l'état complet des filtres, ex :
-- { "sectors": ["semiconducteurs"], "peMax": 80, "revGrowthMin": 20 }
-- ------------------------------------------------------------
create table if not exists public.saved_filters (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references public.profiles(id) on delete cascade,
  name        text not null,
  filters     jsonb not null default '{}'::jsonb,
  is_default  boolean not null default false,
  created_at  timestamptz not null default now()
);

create index if not exists saved_filters_user_id_idx on public.saved_filters(user_id);

alter table public.saved_filters enable row level security;

create policy "saved_filters_select_own"
  on public.saved_filters for select
  using (auth.uid() = user_id);

create policy "saved_filters_insert_own"
  on public.saved_filters for insert
  with check (auth.uid() = user_id);

create policy "saved_filters_update_own"
  on public.saved_filters for update
  using (auth.uid() = user_id);

create policy "saved_filters_delete_own"
  on public.saved_filters for delete
  using (auth.uid() = user_id);


-- ------------------------------------------------------------
-- 3. WATCHLIST — actions suivies (pas encore en portefeuille)
-- ------------------------------------------------------------
create table if not exists public.watchlist (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles(id) on delete cascade,
  ticker        text not null,
  company_name  text not null,
  notes         text,
  added_at      timestamptz not null default now(),
  unique (user_id, ticker)
);

create index if not exists watchlist_user_id_idx on public.watchlist(user_id);

alter table public.watchlist enable row level security;

create policy "watchlist_select_own"
  on public.watchlist for select
  using (auth.uid() = user_id);

create policy "watchlist_insert_own"
  on public.watchlist for insert
  with check (auth.uid() = user_id);

create policy "watchlist_update_own"
  on public.watchlist for update
  using (auth.uid() = user_id);

create policy "watchlist_delete_own"
  on public.watchlist for delete
  using (auth.uid() = user_id);


-- ------------------------------------------------------------
-- 4. PORTFOLIO — positions réellement détenues
-- ------------------------------------------------------------
create table if not exists public.portfolio (
  id                  uuid primary key default gen_random_uuid(),
  user_id             uuid not null references public.profiles(id) on delete cascade,
  ticker              text not null,
  company_name        text not null,
  quantity            numeric(18, 6) not null check (quantity > 0),
  avg_purchase_price  numeric(18, 4) not null check (avg_purchase_price >= 0),
  currency            text not null default 'USD',
  notes               text,
  purchased_at        date,
  created_at          timestamptz not null default now()
);

create index if not exists portfolio_user_id_idx on public.portfolio(user_id);
create index if not exists portfolio_ticker_idx  on public.portfolio(ticker);

alter table public.portfolio enable row level security;

create policy "portfolio_select_own"
  on public.portfolio for select
  using (auth.uid() = user_id);

create policy "portfolio_insert_own"
  on public.portfolio for insert
  with check (auth.uid() = user_id);

create policy "portfolio_update_own"
  on public.portfolio for update
  using (auth.uid() = user_id);

create policy "portfolio_delete_own"
  on public.portfolio for delete
  using (auth.uid() = user_id);


-- ------------------------------------------------------------
-- updated_at trigger helper (utilisé sur profiles)
-- ------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute procedure public.set_updated_at();
