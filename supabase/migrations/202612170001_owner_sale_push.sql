-- Owner push subscriptions for sale alerts. Safe additive migration; no ERP rows are changed.
create table if not exists public.owner_push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now()
);
alter table public.owner_push_subscriptions enable row level security;

-- Idempotency ledger prevents repeated notifications for the same sale.
create table if not exists public.owner_sale_push_events (
  sale_id text primary key,
  created_at timestamptz not null default now()
);
alter table public.owner_sale_push_events enable row level security;
revoke all on public.owner_sale_push_events from public, anon, authenticated;

revoke all on public.owner_push_subscriptions from anon, public;
grant select, insert, update, delete on public.owner_push_subscriptions to authenticated;

drop policy if exists "Owner manages own push subscriptions" on public.owner_push_subscriptions;
create policy "Owner manages own push subscriptions"
  on public.owner_push_subscriptions for all to authenticated
  using (
    user_id = auth.uid()
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner')
  )
  with check (
    user_id = auth.uid()
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner')
  );

-- Require each newly appended cashier sale to identify its authenticated seller.
-- This prevents a cashier from requesting notifications for another user's sale.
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
  select role into v_role from public.profiles where id = auth.uid();
  if v_role is null then raise exception 'Profile not found'; end if;

  insert into public.erp_write_limits(user_id, window_started_at, request_count)
  values (auth.uid(), now(), 1)
  on conflict (user_id) do update
    set window_started_at = case when public.erp_write_limits.window_started_at <= now() - interval '1 minute' then now() else public.erp_write_limits.window_started_at end,
        request_count = case when public.erp_write_limits.window_started_at <= now() - interval '1 minute' then 1 else public.erp_write_limits.request_count + 1 end
  returning request_count into v_write_count;
  if v_write_count > 30 then raise exception 'Too many updates. Please wait a minute and try again.'; end if;

  if jsonb_typeof(p_payload) is distinct from 'object'
     or jsonb_typeof(p_payload->'items') is distinct from 'array'
     or jsonb_typeof(p_payload->'sales') is distinct from 'array'
     or jsonb_typeof(p_payload->'restocks') is distinct from 'array' then
    raise exception 'Invalid ERP data';
  end if;

  select payload into v_old from public.erp_state where id = 1 for update;
  if v_role = 'owner' then
    insert into public.erp_state(id, payload, updated_at, updated_by)
    values (1, p_payload, now(), auth.uid())
    on conflict (id) do update set payload = excluded.payload, updated_at = now(), updated_by = auth.uid();
    return;
  end if;
  if v_old is null then raise exception 'Owner must initialize the ERP first'; end if;
  if p_payload->'opening' is distinct from v_old->'opening' then raise exception 'Cashier cannot edit opening balance'; end if;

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

  if jsonb_array_length(v_old_items) > 0 then
    for v_i in 0..jsonb_array_length(v_old_items)-1 loop
      v_item_old := v_old_items->v_i;
      v_item_new := v_new_items->v_i;
      if (v_item_old - 'pcs') is distinct from (v_item_new - 'pcs') then raise exception 'Cashier cannot change product details, costs or prices'; end if;
      v_item_id := v_item_old->>'id';
      v_ppb := (v_item_old->>'ppb')::numeric;
      if v_ppb <= 0 then raise exception 'Invalid pieces per bale for product %', v_item_id; end if;
      v_expected := (v_item_old->>'pcs')::numeric;

      if jsonb_array_length(v_new_sales) > jsonb_array_length(v_old_sales) then
        for v_j in jsonb_array_length(v_old_sales)..jsonb_array_length(v_new_sales)-1 loop
          v_sale := v_new_sales->v_j;
          if v_sale->>'sellerId' is distinct from auth.uid()::text then
            raise exception 'Sale seller does not match authenticated cashier';
          end if;
          if v_sale->>'item' = v_item_id then
            v_qty := nullif(v_sale->>'qty','')::numeric;
            v_price := nullif(v_sale->>'price','')::numeric;
            v_total := nullif(v_sale->>'total','')::numeric;
            v_cost := nullif(v_sale->>'cost','')::numeric;
            v_type := v_sale->>'type';
            if v_qty is null or v_qty <= 0 then raise exception 'Sale quantity must be positive'; end if;
            if v_price is null or v_price < 0 or v_total is null or v_total <> v_qty * v_price or v_cost is null or v_cost < 0 then raise exception 'Invalid sale amount'; end if;
            if v_type = 'belo' then v_delta := v_qty * v_ppb;
            elsif v_type = 'nusu' then v_delta := v_qty * v_ppb / 2;
            elsif v_type in ('jumla','reja') then v_delta := v_qty;
            else raise exception 'Invalid sale type'; end if;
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
            if v_cost is null or v_cost <= 0 or v_total is null or v_total <> v_bales * v_cost or v_restock->>'source' not in ('sales','capital') then raise exception 'Invalid restock amount or source'; end if;
            v_expected := v_expected + v_bales * v_ppb;
          end if;
        end loop;
      end if;
      if v_expected < 0 then raise exception 'Insufficient stock for product %', v_item_id; end if;
      if (v_item_new->>'pcs')::numeric is distinct from v_expected then raise exception 'Stock balance does not match transactions for product %', v_item_id; end if;
    end loop;
  end if;

  -- Reject newly appended transactions that reference unknown products.
  for v_i in jsonb_array_length(v_old_sales)..jsonb_array_length(v_new_sales)-1 loop
    if not exists (select 1 from jsonb_array_elements(v_old_items) x where x->>'id' = v_new_sales->v_i->>'item') then
      raise exception 'Sale references an unknown product';
    end if;
  end loop;
  for v_i in jsonb_array_length(v_old_restocks)..jsonb_array_length(v_new_restocks)-1 loop
    if not exists (select 1 from jsonb_array_elements(v_old_items) x where x->>'id' = v_new_restocks->v_i->>'item') then
      raise exception 'Restock references an unknown product';
    end if;
  end loop;

  insert into public.erp_state(id, payload, updated_at, updated_by)
  values (1, p_payload, now(), auth.uid())
  on conflict (id) do update set payload = excluded.payload, updated_at = now(), updated_by = auth.uid();
end;
$$;

revoke all on function public.save_erp_state(jsonb) from public;
grant execute on function public.save_erp_state(jsonb) to authenticated;
