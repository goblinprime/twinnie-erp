-- Twinnie ERP Supabase schema. Safe to run again.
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
drop policy if exists "Users can read their own profile" on public.profiles;
create policy "Users can read their own profile" on public.profiles for select to authenticated using (id = auth.uid());
drop policy if exists "Users can read shared ERP state" on public.erp_state;
create policy "Users can read shared ERP state" on public.erp_state for select to authenticated using (true);
drop policy if exists "Only owner can insert ERP state" on public.erp_state;
create policy "Only owner can insert ERP state" on public.erp_state for insert to authenticated with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner'));
drop policy if exists "Only owner can update ERP state" on public.erp_state;
create policy "Only owner can update ERP state" on public.erp_state for update to authenticated using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner')) with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner'));

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, role)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''), 'cashier')
  on conflict (id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

-- Owner may replace shared ERP state. Cashier may only append sales/restocks and
-- adjust stock counts; cannot change product definitions, prices, opening cash or history.
create or replace function public.save_erp_state(p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
  v_old jsonb;
  v_old_sales jsonb;
  v_old_restocks jsonb;
  v_new_sales jsonb;
  v_new_restocks jsonb;
  v_old_items jsonb;
  v_new_items jsonb;
  v_i integer;
begin
  select role into v_role from public.profiles where id = auth.uid();
  if v_role is null then raise exception 'Profile not found'; end if;
  if jsonb_typeof(p_payload) <> 'object'
     or jsonb_typeof(p_payload->'items') <> 'array'
     or jsonb_typeof(p_payload->'sales') <> 'array'
     or jsonb_typeof(p_payload->'restocks') <> 'array' then
    raise exception 'Invalid ERP data';
  end if;

  select payload into v_old from public.erp_state where id = 1 for update;
  if v_role = 'owner' then
    insert into public.erp_state(id,payload,updated_at,updated_by)
    values (1,p_payload,now(),auth.uid())
    on conflict (id) do update set payload=excluded.payload,updated_at=now(),updated_by=auth.uid();
    return;
  end if;

  if v_old is null then raise exception 'Owner must initialize the ERP first'; end if;
  if p_payload->'opening' is distinct from v_old->'opening' then raise exception 'Cashier cannot edit opening balance'; end if;
  v_old_sales := coalesce(v_old->'sales','[]'::jsonb);
  v_old_restocks := coalesce(v_old->'restocks','[]'::jsonb);
  v_new_sales := p_payload->'sales';
  v_new_restocks := p_payload->'restocks';
  if jsonb_array_length(v_new_sales) < jsonb_array_length(v_old_sales)
     or jsonb_array_length(v_new_restocks) < jsonb_array_length(v_old_restocks) then
    raise exception 'Cashier cannot delete transaction history';
  end if;
  if jsonb_array_length(v_old_sales) > 0 then
    for v_i in 0..jsonb_array_length(v_old_sales)-1 loop
      if v_new_sales->v_i is distinct from v_old_sales->v_i then raise exception 'Existing sales cannot be changed'; end if;
    end loop;
  end if;
  if jsonb_array_length(v_old_restocks) > 0 then
    for v_i in 0..jsonb_array_length(v_old_restocks)-1 loop
      if v_new_restocks->v_i is distinct from v_old_restocks->v_i then raise exception 'Existing restocks cannot be changed'; end if;
    end loop;
  end if;
  v_old_items := v_old->'items';
  v_new_items := p_payload->'items';
  if jsonb_array_length(v_old_items) <> jsonb_array_length(v_new_items) then raise exception 'Cashier cannot add or remove products'; end if;
  for v_i in 0..jsonb_array_length(v_old_items)-1 loop
    if (v_old_items->v_i) - 'pcs' <> (v_new_items->v_i) - 'pcs' then
      raise exception 'Cashier cannot change product details or prices';
    end if;
  end loop;
  insert into public.erp_state(id,payload,updated_at,updated_by)
  values (1,p_payload,now(),auth.uid())
  on conflict (id) do update set payload=excluded.payload,updated_at=now(),updated_by=auth.uid();
end;
$$;
revoke all on function public.save_erp_state(jsonb) from public;
grant execute on function public.save_erp_state(jsonb) to authenticated;
