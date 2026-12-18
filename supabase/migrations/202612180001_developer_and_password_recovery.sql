-- Developer role hardening and password-reset audit trail.
-- Safe for existing business data: no ERP rows are deleted or rewritten.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('owner','cashier','developer'));

-- Preserve the existing validated owner/cashier save implementation, but
-- prevent the developer role from reaching its cashier write path.
alter function public.save_erp_state(jsonb) rename to save_erp_state_owner_cashier_legacy;
revoke all on function public.save_erp_state_owner_cashier_legacy(jsonb) from public, anon, authenticated;

create or replace function public.save_erp_state(p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_role text;
begin
  select p.role into v_role from public.profiles p where p.id = auth.uid();
  if v_role is null then raise exception 'Profile not found'; end if;
  if v_role = 'developer' then
    raise exception 'Developer accounts are read-only and cannot change business data';
  end if;
  if v_role not in ('owner','cashier') then raise exception 'Role not permitted'; end if;
  perform public.save_erp_state_owner_cashier_legacy(p_payload);
end;
$$;
revoke all on function public.save_erp_state(jsonb) from public, anon;
grant execute on function public.save_erp_state(jsonb) to authenticated;

create table if not exists public.password_reset_audit (
  id bigint generated always as identity primary key,
  email text not null,
  requested_at timestamptz not null default now(),
  status text not null default 'requested' check (status in ('requested','completed')),
  completed_at timestamptz
);
create index if not exists password_reset_audit_email_requested_idx
  on public.password_reset_audit (lower(email), requested_at desc);
alter table public.password_reset_audit enable row level security;
drop policy if exists "Owner can read password reset audit" on public.password_reset_audit;
create policy "Owner can read password reset audit"
  on public.password_reset_audit for select to authenticated
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'owner'));
revoke all on public.password_reset_audit from public, anon, authenticated;
grant select on public.password_reset_audit to authenticated;

create or replace function public.log_password_reset_request(p_email text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_email text := lower(trim(coalesce(p_email,'')));
begin
  if length(v_email) < 5 or length(v_email) > 254 or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'Invalid email address';
  end if;
  -- Avoid duplicate audit rows from repeated clicks in a short interval.
  if exists (select 1 from public.password_reset_audit a
             where lower(a.email) = v_email and a.requested_at > now() - interval '60 seconds') then
    return;
  end if;
  insert into public.password_reset_audit(email) values (v_email);
end;
$$;
revoke all on function public.log_password_reset_request(text) from public;
grant execute on function public.log_password_reset_request(text) to anon, authenticated;

create or replace function public.complete_password_reset_request()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_email text := lower(coalesce(auth.jwt() ->> 'email',''));
begin
  if auth.uid() is null or v_email = '' then raise exception 'Authentication required'; end if;
  update public.password_reset_audit
    set status = 'completed', completed_at = now()
    where id = (
      select a.id from public.password_reset_audit a
      where lower(a.email) = v_email and a.status = 'requested'
      order by a.requested_at desc limit 1
    );
end;
$$;
revoke all on function public.complete_password_reset_request() from public, anon;
grant execute on function public.complete_password_reset_request() to authenticated;
