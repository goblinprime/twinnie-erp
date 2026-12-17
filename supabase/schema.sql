-- Twinnie ERP: initial Supabase schema
-- Run this in Supabase Dashboard > SQL Editor.
-- All application records live in one shared state row during the first migration.
-- Authenticated users can read it. Only the Owner role can replace it.
-- Cashier write operations will be moved to validated database RPCs before enabling cashier sales.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  role text not null default 'cashier' check (role in ('owner','cashier')),
  created_at timestamptz not null default now()
);

create table if not exists public.erp_state (
  id integer primary key check (id = 1),
  payload jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

alter table public.profiles enable row level security;
alter table public.erp_state enable row level security;

create policy "Users can read their own profile"
on public.profiles for select to authenticated
using (id = auth.uid());

create policy "Users can read shared ERP state"
on public.erp_state for select to authenticated
using (true);

create policy "Only owner can insert ERP state"
on public.erp_state for insert to authenticated
with check (
  exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner')
);

create policy "Only owner can update ERP state"
on public.erp_state for update to authenticated
using (
  exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner')
)
with check (
  exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner')
);

-- Automatically create a cashier profile for every new authenticated account.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, role)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''), 'cashier');
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- IMPORTANT: after creating the two accounts, promote the Owner account manually:
-- update public.profiles set role = 'owner' where id = (select id from auth.users where email = 'OWNER_EMAIL');
