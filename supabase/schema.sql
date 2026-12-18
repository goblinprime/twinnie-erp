-- Twinnie ERP Supabase schema. Safe to re-run; does not seed or delete business data.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  role text not null default 'cashier' check (role in ('owner','cashier','developer')),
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
create policy "Users can read their own profile"
  on public.profiles for select to authenticated
  using (id = auth.uid());

drop policy if exists "Users can read shared ERP state" on public.erp_state;
create policy "Users can read shared ERP state"
  on public.erp_state for select to authenticated using (true);

drop policy if exists "Only owner can insert ERP state" on public.erp_state;
create policy "Only owner can insert ERP state"
  on public.erp_state for insert to authenticated
  with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner'));

drop policy if exists "Only owner can update ERP state" on public.erp_state;
create policy "Only owner can update ERP state"
  on public.erp_state for update to authenticated
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner'))
  with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner'));

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, role)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''), 'cashier')
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Server-side per-user write throttling for the ERP save RPC.
create table if not exists public.erp_write_limits (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_started_at timestamptz not null default now(),
  request_count integer not null default 0 check (request_count >= 0)
);
alter table public.erp_write_limits enable row level security;
revoke all on public.erp_write_limits from public, anon, authenticated;

-- Owner can manage the catalogue and replace the state.
-- Cashier can only append valid sales/restocks and the resulting stock balance is
-- recomputed server-side from those transactions. Cashier cannot change prices,
-- product details, opening balance, or existing transaction history.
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
  v_item_old jsonb;
  v_item_new jsonb;
  v_item_id text;
  v_ppb numeric;
  v_expected numeric;
  v_i integer;
  v_j integer;
  v_sale jsonb;
  v_restock jsonb;
  v_qty numeric;
  v_price numeric;
  v_total numeric;
  v_cost numeric;
  v_bales numeric;
  v_type text;
  v_delta numeric;
  v_write_count integer;
begin
  select role into v_role
  from public.profiles
  where id = auth.uid();

  if v_role is null then
    raise exception 'Profile not found';
  end if;

  -- Limit authenticated ERP writes to 30 per user per rolling minute.
  insert into public.erp_write_limits(user_id, window_started_at, request_count)
  values (auth.uid(), now(), 1)
  on conflict (user_id) do update
    set window_started_at = case
          when public.erp_write_limits.window_started_at <= now() - interval '1 minute'
          then now() else public.erp_write_limits.window_started_at end,
        request_count = case
          when public.erp_write_limits.window_started_at <= now() - interval '1 minute'
          then 1 else public.erp_write_limits.request_count + 1 end
  returning request_count into v_write_count;

  if v_write_count > 30 then
    raise exception 'Too many updates. Please wait a minute and try again.';
  end if;

  if jsonb_typeof(p_payload) is distinct from 'object'
     or jsonb_typeof(p_payload->'items') is distinct from 'array'
     or jsonb_typeof(p_payload->'sales') is distinct from 'array'
     or jsonb_typeof(p_payload->'restocks') is distinct from 'array' then
    raise exception 'Invalid ERP data';
  end if;

  select payload into v_old
  from public.erp_state
  where id = 1
  for update;

  if v_role = 'owner' then
    insert into public.erp_state(id, payload, updated_at, updated_by)
    values (1, p_payload, now(), auth.uid())
    on conflict (id) do update
      set payload = excluded.payload, updated_at = now(), updated_by = auth.uid();
    return;
  end if;

  if v_old is null then
    raise exception 'Owner must initialize the ERP first';
  end if;

  if p_payload->'opening' is distinct from v_old->'opening' then
    raise exception 'Cashier cannot edit opening balance';
  end if;

  v_old_sales := coalesce(v_old->'sales', '[]'::jsonb);
  v_old_restocks := coalesce(v_old->'restocks', '[]'::jsonb);
  v_new_sales := p_payload->'sales';
  v_new_restocks := p_payload->'restocks';

  if jsonb_array_length(v_new_sales) < jsonb_array_length(v_old_sales)
     or jsonb_array_length(v_new_restocks) < jsonb_array_length(v_old_restocks) then
    raise exception 'Cashier cannot delete transaction history';
  end if;

  if jsonb_array_length(v_old_sales) > 0 then
    for v_i in 0..jsonb_array_length(v_old_sales)-1 loop
      if v_new_sales->v_i is distinct from v_old_sales->v_i then
        raise exception 'Existing sales cannot be changed';
      end if;
    end loop;
  end if;

  if jsonb_array_length(v_old_restocks) > 0 then
    for v_i in 0..jsonb_array_length(v_old_restocks)-1 loop
      if v_new_restocks->v_i is distinct from v_old_restocks->v_i then
        raise exception 'Existing restocks cannot be changed';
      end if;
    end loop;
  end if;

  v_old_items := v_old->'items';
  v_new_items := p_payload->'items';

  if jsonb_array_length(v_old_items) <> jsonb_array_length(v_new_items) then
    raise exception 'Cashier cannot add or remove products';
  end if;

  -- Product definitions remain fixed; only pcs may change, and it must reconcile
  -- exactly with the appended transaction records.
  if jsonb_array_length(v_old_items) > 0 then
    for v_i in 0..jsonb_array_length(v_old_items)-1 loop
      v_item_old := v_old_items->v_i;
      v_item_new := v_new_items->v_i;

      if (v_item_old - 'pcs') is distinct from (v_item_new - 'pcs') then
        raise exception 'Cashier cannot change product details, costs or prices';
      end if;

      v_item_id := v_item_old->>'id';
      v_ppb := (v_item_old->>'ppb')::numeric;
      if v_ppb <= 0 then
        raise exception 'Invalid pieces per bale for product %', v_item_id;
      end if;

      v_expected := (v_item_old->>'pcs')::numeric;

      if jsonb_array_length(v_new_sales) > jsonb_array_length(v_old_sales) then
        for v_j in jsonb_array_length(v_old_sales)..jsonb_array_length(v_new_sales)-1 loop
          v_sale := v_new_sales->v_j;
          if v_sale->>'item' = v_item_id then
            v_qty := nullif(v_sale->>'qty','')::numeric;
            v_price := nullif(v_sale->>'price','')::numeric;
            v_total := nullif(v_sale->>'total','')::numeric;
            v_cost := nullif(v_sale->>'cost','')::numeric;
            v_type := v_sale->>'type';
            if v_qty is null or v_qty <= 0 then raise exception 'Sale quantity must be positive'; end if;
            if v_price is null or v_price < 0 or v_total is null or v_total <> v_qty * v_price
               or v_cost is null or v_cost < 0 then
              raise exception 'Invalid sale amount';
            end if;
            if v_type = 'belo' then
              v_delta := v_qty * v_ppb;
            elsif v_type = 'nusu' then
              v_delta := v_qty * v_ppb / 2;
            elsif v_type in ('jumla','reja') then
              v_delta := v_qty;
            else
              raise exception 'Invalid sale type';
            end if;
            v_expected := v_expected - v_delta;
          end if;
        end loop;
      end if;

      if jsonb_array_length(v_new_restocks) > jsonb_array_length(v_old_restocks) then
        for v_j in jsonb_array_length(v_old_restocks)..jsonb_array_length(v_new_restocks)-1 loop
          v_restock := v_new_restocks->v_j;
          if v_restock->>'item' = v_item_id then
            v_bales := nullif(v_restock->>'bales','')::numeric;
            v_cost := nullif(v_restock->>'cost','')::numeric;
            v_total := nullif(v_restock->>'total','')::numeric;
            if v_bales is null or v_bales <= 0 then raise exception 'Restock quantity must be positive'; end if;
            if v_cost is null or v_cost <= 0 or v_total is null or v_total <> v_bales * v_cost
               or v_restock->>'source' not in ('sales','capital') then
              raise exception 'Invalid restock amount or source';
            end if;
            v_expected := v_expected + v_bales * v_ppb;
          end if;
        end loop;
      end if;

      if v_expected < 0 then
        raise exception 'Insufficient stock for product %', v_item_id;
      end if;
      if (v_item_new->>'pcs')::numeric is distinct from v_expected then
        raise exception 'Stock balance does not match transactions for product %', v_item_id;
      end if;
    end loop;
  end if;

  -- Reject newly appended transactions that reference unknown products.
  for v_i in jsonb_array_length(v_old_sales)..jsonb_array_length(v_new_sales)-1 loop
    if not exists (
      select 1 from jsonb_array_elements(v_old_items) x
      where x->>'id' = v_new_sales->v_i->>'item'
    ) then
      raise exception 'Sale references an unknown product';
    end if;
  end loop;

  for v_i in jsonb_array_length(v_old_restocks)..jsonb_array_length(v_new_restocks)-1 loop
    if not exists (
      select 1 from jsonb_array_elements(v_old_items) x
      where x->>'id' = v_new_restocks->v_i->>'item'
    ) then
      raise exception 'Restock references an unknown product';
    end if;
  end loop;

  insert into public.erp_state(id, payload, updated_at, updated_by)
  values (1, p_payload, now(), auth.uid())
  on conflict (id) do update
    set payload = excluded.payload, updated_at = now(), updated_by = auth.uid();
end;
$$;

revoke all on function public.save_erp_state(jsonb) from public;
grant execute on function public.save_erp_state(jsonb) to authenticated;
