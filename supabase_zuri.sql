-- Zuri database setup. Paste this whole file into Supabase > SQL Editor > New query > Run.
-- Safe to run more than once. It only creates tables and functions that start with zuri_.
-- It does not touch GearLink tables. It reuses GearLink's public.is_admin() when it exists.

create extension if not exists pgcrypto;

-- ---------- admins ----------
create table if not exists public.zuri_admins (user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.zuri_admins enable row level security;

create or replace function public.zuri_admin() returns boolean
language plpgsql stable security definer set search_path = public as $$
declare r boolean;
begin
  if auth.uid() is null then return false; end if;
  if exists (select 1 from public.zuri_admins where user_id = auth.uid()) then return true; end if;
  begin
    execute 'select public.is_admin()' into r;
  exception when others then
    r := false;
  end;
  return coalesce(r, false);
end $$;

-- ---------- tables ----------
create table if not exists public.zuri_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text, phone text, email text, city text, role text default 'Traveller',
  created_at timestamptz not null default now()
);
create table if not exists public.zuri_vehicles (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  mode text not null default 'safari',
  draft boolean not null default false,
  verified boolean not null default false,
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.zuri_bookings (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.zuri_vehicles(id) on delete cascade,
  owner_id uuid not null,
  renter_id uuid not null,
  status text not null check (status in ('requested','confirmed','active','completed','declined','blocked')),
  start_date date not null,
  end_date date not null,
  days int,
  total numeric not null default 0,
  rating int check (rating between 1 and 5),
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists zuri_bookings_vehicle on public.zuri_bookings(vehicle_id, status);
create index if not exists zuri_bookings_renter on public.zuri_bookings(renter_id);
create index if not exists zuri_bookings_owner on public.zuri_bookings(owner_id);
create table if not exists public.zuri_plans (
  user_id uuid primary key references auth.users(id) on delete cascade,
  tier text not null check (tier in ('silver','gold','platinum')),
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
create table if not exists public.zuri_plan_requests (
  user_id uuid primary key references auth.users(id) on delete cascade,
  tier text not null check (tier in ('silver','gold','platinum')),
  name text,
  created_at timestamptz not null default now()
);

alter table public.zuri_profiles enable row level security;
alter table public.zuri_vehicles enable row level security;
alter table public.zuri_bookings enable row level security;
alter table public.zuri_plans enable row level security;
alter table public.zuri_plan_requests enable row level security;

-- ---------- policies ----------
drop policy if exists zp_sel on public.zuri_profiles;
drop policy if exists zp_ins on public.zuri_profiles;
drop policy if exists zp_upd on public.zuri_profiles;
create policy zp_sel on public.zuri_profiles for select to authenticated using (id = auth.uid() or public.zuri_admin());
create policy zp_ins on public.zuri_profiles for insert to authenticated with check (id = auth.uid());
create policy zp_upd on public.zuri_profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists zv_sel on public.zuri_vehicles;
drop policy if exists zv_ins on public.zuri_vehicles;
drop policy if exists zv_upd on public.zuri_vehicles;
drop policy if exists zv_del on public.zuri_vehicles;
create policy zv_sel on public.zuri_vehicles for select to anon, authenticated using (draft = false or owner_id = auth.uid() or public.zuri_admin());
create policy zv_ins on public.zuri_vehicles for insert to authenticated with check (owner_id = auth.uid());
create policy zv_upd on public.zuri_vehicles for update to authenticated using (owner_id = auth.uid() or public.zuri_admin()) with check (owner_id = auth.uid() or public.zuri_admin());
create policy zv_del on public.zuri_vehicles for delete to authenticated using (owner_id = auth.uid() or public.zuri_admin());

-- bookings: readable by the renter, the owner and admins. All changes go through the functions below.
drop policy if exists zb_sel on public.zuri_bookings;
create policy zb_sel on public.zuri_bookings for select to authenticated using (renter_id = auth.uid() or owner_id = auth.uid() or public.zuri_admin());

drop policy if exists zpl_sel on public.zuri_plans;
drop policy if exists zpl_all on public.zuri_plans;
create policy zpl_sel on public.zuri_plans for select to anon, authenticated using (true);
create policy zpl_all on public.zuri_plans for all to authenticated using (public.zuri_admin()) with check (public.zuri_admin());

drop policy if exists zpr_sel on public.zuri_plan_requests;
drop policy if exists zpr_ins on public.zuri_plan_requests;
drop policy if exists zpr_upd on public.zuri_plan_requests;
drop policy if exists zpr_del on public.zuri_plan_requests;
create policy zpr_sel on public.zuri_plan_requests for select to authenticated using (user_id = auth.uid() or public.zuri_admin());
create policy zpr_ins on public.zuri_plan_requests for insert to authenticated with check (user_id = auth.uid());
create policy zpr_upd on public.zuri_plan_requests for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy zpr_del on public.zuri_plan_requests for delete to authenticated using (public.zuri_admin());

-- ---------- protect the verified flag and the owner ----------
create or replace function public.zuri_guard_vehicle() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if not public.zuri_admin() then new.verified := false; end if;
  else
    if not public.zuri_admin() then
      new.verified := old.verified;
      new.owner_id := old.owner_id;
      if (new.data->>'plate') is distinct from (old.data->>'plate') then new.verified := false; end if;
    end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists zuri_guard_vehicle_t on public.zuri_vehicles;
create trigger zuri_guard_vehicle_t before insert or update on public.zuri_vehicles
  for each row execute function public.zuri_guard_vehicle();

-- ---------- public read helpers (no personal data) ----------
create or replace function public.zuri_busy()
returns table(vehicle_id uuid, start_date date, end_date date, status text)
language sql stable security definer set search_path = public as $$
  select vehicle_id, start_date, end_date, status from public.zuri_bookings
  where status in ('confirmed','active','blocked') and end_date >= current_date
$$;
create or replace function public.zuri_ratings()
returns table(vehicle_id uuid, avg numeric, n bigint)
language sql stable security definer set search_path = public as $$
  select vehicle_id, round(avg(rating)::numeric, 2), count(*) from public.zuri_bookings
  where rating is not null group by vehicle_id
$$;

-- ---------- booking functions ----------
create or replace function public.zuri_request_booking(
  p_vehicle uuid, p_start date, p_days int, p_addons jsonb, p_pay text, p_note text, p_rname text, p_rphone text)
returns public.zuri_bookings
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid(); v public.zuri_vehicles; e date; mins int; unit numeric; extra numeric := 0;
  a text; ptier text; st text := 'requested'; r public.zuri_bookings;
  prices jsonb := '{"Rooftop tent":15,"12V fridge":10,"Starlink Mini kit":12,"Child seat":5,"Recovery tracks":8}';
begin
  if me is null then raise exception 'Sign in first'; end if;
  select * into v from public.zuri_vehicles where id = p_vehicle and draft = false;
  if not found then raise exception 'This vehicle is not available'; end if;
  if v.owner_id = me then raise exception 'You cannot book your own vehicle'; end if;
  mins := coalesce((v.data->>'minDays')::int, 1);
  if p_days is null or p_days < 1 or p_days > 60 then raise exception 'Choose between 1 and 60 days'; end if;
  if p_days < mins then raise exception 'Minimum rental is % days', mins; end if;
  if p_start is null or p_start < current_date then raise exception 'Start date is in the past'; end if;
  e := p_start + (p_days - 1);
  if exists (select 1 from public.zuri_bookings b where b.vehicle_id = p_vehicle
             and b.status in ('confirmed','active','blocked') and p_start <= b.end_date and e >= b.start_date) then
    raise exception 'These dates are unavailable';
  end if;
  for a in select jsonb_array_elements_text(coalesce(p_addons, '[]'::jsonb)) loop
    extra := extra + coalesce((prices->>a)::numeric, 0);
  end loop;
  unit := coalesce((v.data->>'price')::numeric, 0) + extra;
  select tier into ptier from public.zuri_plans where user_id = v.owner_id and active;
  if ptier = 'platinum' and coalesce((v.data->>'instant')::boolean, false) then st := 'confirmed'; end if;
  insert into public.zuri_bookings(vehicle_id, owner_id, renter_id, status, start_date, end_date, days, total, data)
  values (p_vehicle, v.owner_id, me, st, p_start, e, p_days, unit * p_days,
          jsonb_build_object('vehicle', v.data->>'name', 'addons', coalesce(p_addons, '[]'::jsonb), 'pay', left(coalesce(p_pay,''),60),
                             'note', left(coalesce(p_note,''),500), 'rname', left(coalesce(p_rname,''),80), 'rphone', left(coalesce(p_rphone,''),30)))
  returning * into r;
  return r;
end $$;

create or replace function public.zuri_booking_act(p_id uuid, p_action text)
returns public.zuri_bookings
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b public.zuri_bookings;
begin
  if me is null then raise exception 'Sign in first'; end if;
  select * into b from public.zuri_bookings where id = p_id for update;
  if not found then raise exception 'Booking not found'; end if;
  if p_action = 'confirm' then
    if b.owner_id <> me or b.status <> 'requested' then raise exception 'Not allowed'; end if;
    if exists (select 1 from public.zuri_bookings o where o.vehicle_id = b.vehicle_id and o.id <> b.id
               and o.status in ('confirmed','active','blocked') and b.start_date <= o.end_date and b.end_date >= o.start_date) then
      raise exception 'These dates are no longer free';
    end if;
    update public.zuri_bookings set status = 'confirmed' where id = p_id returning * into b;
  elsif p_action = 'decline' then
    if b.owner_id <> me or b.status <> 'requested' then raise exception 'Not allowed'; end if;
    update public.zuri_bookings set status = 'declined' where id = p_id returning * into b;
  elsif p_action = 'start' then
    if b.renter_id <> me or b.status <> 'confirmed' then raise exception 'Not allowed'; end if;
    update public.zuri_bookings set status = 'active' where id = p_id returning * into b;
  elsif p_action = 'complete' then
    if (b.renter_id <> me and b.owner_id <> me) or b.status <> 'active' then raise exception 'Not allowed'; end if;
    update public.zuri_bookings set status = 'completed' where id = p_id returning * into b;
  else
    raise exception 'Unknown action';
  end if;
  return b;
end $$;

create or replace function public.zuri_rate(p_id uuid, p_stars int, p_review text)
returns public.zuri_bookings
language plpgsql security definer set search_path = public as $$
declare b public.zuri_bookings;
begin
  if p_stars is null or p_stars < 1 or p_stars > 5 then raise exception 'Choose 1 to 5 stars'; end if;
  update public.zuri_bookings set rating = p_stars, data = data || jsonb_build_object('review', left(coalesce(p_review,''),500))
  where id = p_id and renter_id = auth.uid() and status = 'completed' and rating is null returning * into b;
  if not found then raise exception 'You can rate a completed trip once'; end if;
  return b;
end $$;

create or replace function public.zuri_block(p_vehicle uuid, p_start date, p_end date, p_note text)
returns public.zuri_bookings
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); v public.zuri_vehicles; r public.zuri_bookings;
begin
  select * into v from public.zuri_vehicles where id = p_vehicle and owner_id = me;
  if not found then raise exception 'Not your vehicle'; end if;
  if p_start is null or p_end is null or p_end < p_start then raise exception 'Choose a valid date range'; end if;
  if exists (select 1 from public.zuri_bookings b where b.vehicle_id = p_vehicle and b.status in ('confirmed','active')
             and p_start <= b.end_date and p_end >= b.start_date) then
    raise exception 'Those dates overlap a confirmed booking';
  end if;
  insert into public.zuri_bookings(vehicle_id, owner_id, renter_id, status, start_date, end_date, days, total, data)
  values (p_vehicle, me, me, 'blocked', p_start, p_end, (p_end - p_start) + 1, 0,
          jsonb_build_object('vehicle', v.data->>'name', 'note', left(coalesce(p_note,''),200)))
  returning * into r;
  return r;
end $$;

create or replace function public.zuri_unblock(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from public.zuri_bookings where id = p_id and owner_id = auth.uid() and status = 'blocked';
end $$;

-- ---------- admin functions ----------
create or replace function public.zuri_admin_verify(p_id uuid, p_val boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.zuri_admin() then raise exception 'Admins only'; end if;
  update public.zuri_vehicles set verified = coalesce(p_val, false) where id = p_id;
end $$;

create or replace function public.zuri_admin_stats() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.zuri_admin() then raise exception 'Admins only'; end if;
  return json_build_object(
    'members', (select count(*) from public.zuri_profiles),
    'vehicles', (select count(*) from public.zuri_vehicles),
    'verified', (select count(*) from public.zuri_vehicles where verified),
    'pending_verify', (select count(*) from public.zuri_vehicles where not verified and not draft),
    'bookings', (select count(*) from public.zuri_bookings where status <> 'blocked'),
    'active', (select count(*) from public.zuri_bookings where status = 'active'),
    'plan_requests', (select count(*) from public.zuri_plan_requests r where not exists
                      (select 1 from public.zuri_plans p where p.user_id = r.user_id and p.active)));
end $$;

-- ---------- permissions ----------
grant select on public.zuri_vehicles, public.zuri_plans to anon;
grant select, insert, update, delete on public.zuri_vehicles, public.zuri_plans, public.zuri_plan_requests to authenticated;
grant select, insert, update on public.zuri_profiles to authenticated;
grant select on public.zuri_bookings to authenticated;
revoke all on function public.zuri_request_booking(uuid,date,int,jsonb,text,text,text,text) from public, anon;
revoke all on function public.zuri_booking_act(uuid,text) from public, anon;
revoke all on function public.zuri_rate(uuid,int,text) from public, anon;
revoke all on function public.zuri_block(uuid,date,date,text) from public, anon;
revoke all on function public.zuri_unblock(uuid) from public, anon;
revoke all on function public.zuri_admin_verify(uuid,boolean) from public, anon;
revoke all on function public.zuri_admin_stats() from public, anon;
grant execute on function public.zuri_busy(), public.zuri_ratings(), public.zuri_admin() to anon, authenticated;
grant execute on function public.zuri_request_booking(uuid,date,int,jsonb,text,text,text,text) to authenticated;
grant execute on function public.zuri_booking_act(uuid,text) to authenticated;
grant execute on function public.zuri_rate(uuid,int,text) to authenticated;
grant execute on function public.zuri_block(uuid,date,date,text) to authenticated;
grant execute on function public.zuri_unblock(uuid) to authenticated;
grant execute on function public.zuri_admin_verify(uuid,boolean) to authenticated;
grant execute on function public.zuri_admin_stats() to authenticated;

-- ---------- photo storage ----------
insert into storage.buckets (id, name, public) values ('zuri-photos', 'zuri-photos', true) on conflict (id) do nothing;
drop policy if exists "zuri photos read" on storage.objects;
drop policy if exists "zuri photos upload" on storage.objects;
drop policy if exists "zuri photos delete" on storage.objects;
create policy "zuri photos read" on storage.objects for select using (bucket_id = 'zuri-photos');
create policy "zuri photos upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'zuri-photos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "zuri photos delete" on storage.objects for delete to authenticated
  using (bucket_id = 'zuri-photos' and (storage.foldername(name))[1] = auth.uid()::text);

-- ---------- make yourself an admin (only if GearLink's is_admin() does not already include you) ----------
-- Replace the email, remove the two leading dashes, and run:
-- insert into public.zuri_admins (user_id) select id from auth.users where email = 'YOU@example.com' on conflict do nothing;
