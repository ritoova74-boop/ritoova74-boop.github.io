-- Ritoova v2 : tarifs, répartition côté serveur, codes promo, parrainage, code client, factures, sécurité.
-- À exécuter dans Supabase > SQL Editor après schema.sql, offers.sql et drivers_join.sql. Peut être relancé sans danger.

-- ---------- Administrateur : si la double authentification est activée, elle est obligatoire ----------
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin')
     and (coalesce(auth.jwt()->>'aal','aal1') = 'aal2'
          or not exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status::text = 'verified')) $$;

-- ---------- Réglages ----------
create table if not exists public.settings (key text primary key, value jsonb not null, updated_at timestamptz not null default now());
alter table public.settings enable row level security;
drop policy if exists "réglages : lecture" on public.settings;
drop policy if exists "réglages : admin" on public.settings;
create policy "réglages : lecture" on public.settings for select to anon, authenticated using (true);
create policy "réglages : admin" on public.settings for all to authenticated using (public.is_admin()) with check (public.is_admin());
revoke all on public.settings from anon, authenticated;
grant select on public.settings to anon, authenticated;
grant insert, update on public.settings to authenticated;
insert into public.settings (key, value) values ('pricing', '{}') on conflict (key) do nothing;
insert into public.settings (key, value) values ('banner', '{"on":1,"code":"BIENVENUE10","amount":10,"min":40}') on conflict (key) do nothing;
-- valeurs par défaut ajoutées seulement si elles manquent
update public.settings set value = '{"day":2.0,"night":2.4,"pickup":2.95,"min":30,"t1":30,"t2":100,"d1":15,"d2":30,"free":50,"appr":1.2,"maxR":300,"cap":1,
  "cancelH":12,"lateFee":50,"zavB":45,"zavP":60,"zavV":75,"crlB":95,"crlP":125,"crlV":145,"refA":10}'::jsonb || value where key = 'pricing';

create or replace function public.pset(k text, def numeric) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select (value->>k)::numeric from settings where key = 'pricing'), def) $$;

-- ---------- Profils ----------
alter table public.profiles add column if not exists company text default '';
alter table public.profiles add column if not exists vat text default '';
alter table public.profiles add column if not exists ref_code text;
create unique index if not exists profiles_ref on public.profiles(ref_code);
create or replace function public.new_ref_code() returns text language plpgsql volatile set search_path = public as $$
declare a text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; c text; i int;
begin
  loop
    c := 'R'; for i in 1..6 loop c := c || substr(a, 1 + floor(random() * length(a))::int, 1); end loop;
    exit when not exists (select 1 from profiles where ref_code = c);
  end loop; return c;
end $$;
revoke all on function public.new_ref_code() from public, anon, authenticated;
update public.profiles set ref_code = public.new_ref_code() where ref_code is null;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb); nm text := coalesce(m->>'full_name', m->>'name', '');
begin
  insert into public.profiles (id, email, first, last, phone, terms_at, ref_code)
  values (new.id, new.email,
          left(coalesce(nullif(m->>'first',''), nullif(m->>'given_name',''), split_part(nm,' ',1), ''), 60),
          left(coalesce(nullif(m->>'last',''), nullif(m->>'family_name',''), nullif(trim(substr(nm, length(split_part(nm,' ',1)) + 1)),''), ''), 60),
          left(coalesce(m->>'phone',''), 30),
          case when m ? 'terms' then now() end, public.new_ref_code())
  on conflict (id) do nothing;
  return new;
end $$;
do $$ begin
  begin alter table public.profiles add constraint profiles_len check (char_length(coalesce(first,'')) <= 60 and char_length(coalesce(last,'')) <= 60
    and char_length(coalesce(phone,'')) <= 30 and char_length(coalesce(address,'')) <= 160 and char_length(coalesce(company,'')) <= 120 and char_length(coalesce(vat,'')) <= 30);
  exception when duplicate_object then null; end;
end $$;
revoke all on public.profiles from anon;
revoke insert, update, delete on public.profiles from authenticated;
grant update (first, last, address, phone, terms_at, company, vat) on public.profiles to authenticated;

-- ---------- Chauffeurs : position et plaque ne sont plus publiques ----------
alter table public.drivers add column if not exists licence_until date;
alter table public.drivers add column if not exists insurance_until date;
alter table public.driver_applications add column if not exists licence_until date;
alter table public.driver_applications add column if not exists insurance_until date;
drop policy if exists "chauffeurs : visibles" on public.drivers;
drop policy if exists "chauffeur : sa position" on public.drivers;
drop policy if exists "admin : gérer chauffeurs" on public.drivers;
drop policy if exists "chauffeurs : lecture limitée" on public.drivers;
-- Un client ne voit que le chauffeur de sa course en cours (et au plus tôt 1 h avant une réservation)
create policy "chauffeurs : lecture limitée" on public.drivers for select to authenticated using (
  id = public.my_driver_id() or public.is_admin()
  or exists (select 1 from public.rides r where r.driver_id = drivers.id and r.user_id = auth.uid() and r.status in ('accepted','arrived','onboard')
             and coalesce(nullif(r.data->>'whenAt','')::numeric, 0) < extract(epoch from now()) * 1000 + 3600000));
create policy "chauffeur : sa position" on public.drivers for update to authenticated using (id = public.my_driver_id()) with check (id = public.my_driver_id());
revoke all on public.drivers from anon, authenticated;
grant select on public.drivers to authenticated;
grant update (online, lat, lng, heading, updated_at) on public.drivers to authenticated; -- jamais sa classe, son nom ou sa plaque

-- ---------- Code client à 4 chiffres : visible par le client seulement ----------
create table if not exists public.ride_pins (ride_id text primary key references public.rides(id) on delete cascade, user_id uuid references auth.users on delete cascade, pin text not null, tries int not null default 0);
alter table public.ride_pins enable row level security;
drop policy if exists "code : le sien" on public.ride_pins;
create policy "code : le sien" on public.ride_pins for select to authenticated using (user_id = auth.uid());
revoke all on public.ride_pins from anon, authenticated;
grant select (ride_id, user_id, pin) on public.ride_pins to authenticated;

-- ---------- Codes promo et parrainage ----------
create table if not exists public.promos (
  code text primary key check (code ~ '^[A-Z0-9]{3,20}$'), amount numeric not null check (amount > 0 and amount <= 200), min_total numeric not null default 40,
  first_only boolean not null default false, max_uses int, per_user int not null default 1, only_user uuid references auth.users on delete cascade,
  active boolean not null default true, expires timestamptz, note text, created_at timestamptz not null default now());
alter table public.promos enable row level security;
drop policy if exists "promos : admin" on public.promos;
drop policy if exists "promos : les siens" on public.promos;
create policy "promos : admin" on public.promos for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "promos : les siens" on public.promos for select to authenticated using (only_user = auth.uid());
revoke all on public.promos from anon, authenticated;
grant select, insert, update, delete on public.promos to authenticated;
create table if not exists public.promo_uses (ride_id text primary key references public.rides(id) on delete cascade, code text not null, user_id uuid, amount numeric not null, created_at timestamptz not null default now());
create index if not exists promo_uses_code on public.promo_uses(code);
alter table public.promo_uses enable row level security;
drop policy if exists "promos utilisés : admin" on public.promo_uses;
create policy "promos utilisés : admin" on public.promo_uses for select to authenticated using (public.is_admin());
revoke all on public.promo_uses from anon, authenticated;
grant select on public.promo_uses to authenticated;
insert into public.promos (code, amount, min_total, first_only, note) values ('BIENVENUE10', 10, 40, true, 'Offre de lancement : 10 € sur la première course') on conflict (code) do nothing;

-- Réduction accordée pour ce code, ou erreur « promo:raison »
create or replace function public.promo_amount(uid uuid, p_code text, gross numeric) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare c text := upper(trim(coalesce(p_code,''))); p promos; firsts boolean; amt numeric; mn numeric; n int;
begin
  select * into p from promos where code = c;
  if found then
    if not p.active or (p.expires is not null and p.expires < now()) then raise exception 'promo:expired'; end if;
    if p.only_user is not null and p.only_user <> uid then raise exception 'promo:unknown'; end if;
    amt := p.amount; mn := p.min_total; firsts := p.first_only;
    select count(*) into n from promo_uses u join rides r on r.id = u.ride_id where u.code = c and r.status not in ('cancelled','nodriver');
    if p.max_uses is not null and n >= p.max_uses then raise exception 'promo:used'; end if;
    select count(*) into n from promo_uses u join rides r on r.id = u.ride_id where u.code = c and u.user_id = uid and r.status not in ('cancelled','nodriver');
    if n >= p.per_user then raise exception 'promo:used'; end if;
  elsif exists (select 1 from profiles where ref_code = c and id <> uid) then
    amt := pset('refA', 10); mn := 40; firsts := true;
  else raise exception 'promo:unknown'; end if;
  if firsts and exists (select 1 from rides where user_id = uid and status not in ('cancelled','nodriver')) then raise exception 'promo:first'; end if;
  if gross < mn or gross - amt < pset('min', 30) then raise exception 'promo:min:%', greatest(mn, pset('min', 30) + amt); end if;
  return amt;
end $$;
revoke all on function public.promo_amount(uuid, text, numeric) from public, anon, authenticated;
create or replace function public.promo_check(p_code text, p_gross numeric) returns numeric
language plpgsql stable security definer set search_path = public as $$
begin if auth.uid() is null then raise exception 'Connexion requise'; end if; return promo_amount(auth.uid(), p_code, p_gross); end $$;

-- ---------- Distances et prix plancher (à vol d'oiseau, donc toujours sous le vrai prix) ----------
create or replace function public.km_between(a jsonb, b jsonb) returns numeric language sql immutable as $$
  select (2 * 6371 * asin(least(1, sqrt(power(sin(radians((b->>'lat')::float8 - (a->>'lat')::float8) / 2), 2) +
    cos(radians((a->>'lat')::float8)) * cos(radians((b->>'lat')::float8)) * power(sin(radians((b->>'lng')::float8 - (a->>'lng')::float8) / 2), 2)))))::numeric $$;

create or replace function public.driver_ok(p text, w numeric, mins numeric) returns boolean
language sql stable security definer set search_path = public as $$
  with n as (select extract(epoch from now()) * 1000 as ms)
  select exists (select 1 from drivers d, n where d.id = p
      and ((d.online and d.updated_at > now() - interval '10 minutes') or (w is not null and w > n.ms + 3 * 3600000)))
    and not exists (select 1 from rides r, n where r.driver_id = p and (
         (r.status in ('arrived','onboard') and (w is null or w < n.ms + 3600000))
      or (r.status = 'accepted' and nullif(r.data->>'whenAt','') is null and (w is null or w < n.ms + 2 * 3600000))
      or (r.status = 'accepted' and nullif(r.data->>'whenAt','') is not null
          and abs((r.data->>'whenAt')::numeric - coalesce(w, n.ms)) < (60 + greatest(coalesce(mins,30), coalesce((r.data#>>'{q,minutes}')::numeric,30))) * 60000))) $$;
revoke all on function public.driver_ok(text, numeric, numeric) from public, anon, authenticated;

create or replace function public.can_serve(dcat text, rcat text) returns boolean language sql immutable as $$
  select dcat = rcat or rcat = 'business' or (rcat = 'prestige' and dcat = 'van') $$;

-- Chauffeur libre le plus proche, en km arrondis (sans révéler qui ni où)
create or replace function public.near_driver(p_lat float8, p_lng float8, p_cat text) returns numeric
language sql stable security definer set search_path = public as $$
  select ceil(min(km_between(jsonb_build_object('lat',d.lat,'lng',d.lng), jsonb_build_object('lat',p_lat,'lng',p_lng))) / 5) * 5
  from drivers d where d.lat is not null and can_serve(d.cat, p_cat) and driver_ok(d.id, null, 30) $$;

create or replace function public.price_floor(d jsonb) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare bx jsonb := '{"lat":50.8466,"lng":4.3528}'; cat text := d->>'cat'; k numeric; t1 numeric := pset('t1',30); t2 numeric := pset('t2',100); rate numeric := pset('day',2);
  mult numeric := case cat when 'prestige' then 1.35 when 'van' then 1.6 else 1 end; x text := case cat when 'prestige' then 'P' when 'van' then 'V' else 'B' end; v numeric; far numeric; nr numeric; other jsonb;
begin
  if d->>'type' = 'tour' then return case cat when 'prestige' then 260 when 'van' then 300 else 200 end; end if;
  k := case when d ? 'stop' and d#>>'{stop,lat}' is not null then km_between(d->'from', d->'stop') + km_between(d->'stop', d->'to') else km_between(d->'from', d->'to') end;
  v := (pset('pickup',2.95) + rate * least(k,t1) + rate * (1 - pset('d1',15)/100) * greatest(0, least(k,t2) - t1) + rate * (1 - pset('d2',30)/100) * greatest(0, k - t2)) * mult;
  far := greatest(0, km_between(d->'from', bx) - pset('free',50));
  if far > 0 then
    nr := near_driver((d#>>'{from,lat}')::float8, (d#>>'{from,lng}')::float8, cat);
    if nr is not null and nullif(d->>'whenAt','') is null then far := least(far, greatest(0, nr - 15 - pset('free',50))); end if;
    v := v + far * pset('appr',1.2);
  end if;
  if d->>'type' = 'airport' and d->>'airport' in ('zav','crl') then
    other := case when d->>'dir' = 'to' then d->'from' else d->'to' end;
    if km_between(other, bx) < 12 then v := least(v, pset((d->>'airport') || x, 45)); end if;
  end if;
  return greatest(pset('min',30), round(v * 0.97, 2) - 0.05);
end $$;
revoke all on function public.price_floor(jsonb) from public, anon, authenticated;

-- ---------- File des chauffeurs : calculée par le serveur ----------
create or replace function public.build_queue(d jsonb) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(id order by online desc, score), '[]'::jsonb) from (
    select x.id, x.online, coalesce(km_between(jsonb_build_object('lat',x.lat,'lng',x.lng), d->'from'), 999) + case when x.cat = d->>'cat' then 0 else 3 end
      - case when x.id = d->>'favDriver' then 1000 else 0 end as score
    from drivers x where can_serve(x.cat, d->>'cat') and exists (select 1 from profiles p where p.driver_id = x.id)
      and driver_ok(x.id, nullif(d->>'whenAt','')::numeric, (d#>>'{q,minutes}')::numeric)) q $$;
revoke all on function public.build_queue(jsonb) from public, anon, authenticated;

-- Propose la course au chauffeur suivant : 1 minute s'il est en service, plus longtemps pour une réservation prise alors qu'il est hors service
create or replace function public.offer_next(p_id text) returns text
language plpgsql security definer set search_path = public as $$
declare r rides; q jsonb; i int; nxt text; ms numeric := floor(extract(epoch from now()) * 1000); w numeric; win numeric := 60000;
begin
  select * into r from rides where id = p_id for update; if not found or r.status <> 'searching' then return null; end if;
  q := coalesce(r.data->'queue','[]'::jsonb); i := coalesce((r.data->>'offerIdx')::int,-1); w := nullif(r.data->>'whenAt','')::numeric;
  loop i := i + 1; exit when i >= jsonb_array_length(q);
    if driver_ok(q->>i, w, (r.data#>>'{q,minutes}')::numeric) then nxt := q->>i; exit; end if; end loop;
  if nxt is null then
    update rides set status = 'nodriver', offer_to = null, updated_at = now(), data = r.data || jsonb_build_object('offerIdx', i, 'offerTo', null, 'refund', 'due') where id = p_id;
  else
    if w is not null and not exists (select 1 from drivers where id = nxt and online and updated_at > now() - interval '10 minutes') then
      win := greatest(60000, least(10 * 3600000, (w - ms) - 2 * 3600000)); end if;
    update rides set offer_to = nxt, updated_at = now(), data = r.data || jsonb_build_object('offerIdx', i, 'offerTo', nxt, 'offerExp', ms + win) where id = p_id;
  end if;
  return nxt;
end $$;
revoke all on function public.offer_next(text) from public, anon, authenticated;

create or replace function public.advance_offers() returns integer
language plpgsql security definer set search_path = public as $$
declare r record; ms numeric := extract(epoch from now()) * 1000; n int := 0;
begin
  for r in select id from rides where status = 'searching'
      and (offer_to is null or coalesce((data->>'offerExp')::numeric,0) < ms or not driver_ok(offer_to, nullif(data->>'whenAt','')::numeric, (data#>>'{q,minutes}')::numeric))
      for update skip locked loop perform offer_next(r.id); n := n + 1; end loop;
  return n;
end $$;
revoke all on function public.advance_offers() from public, anon, authenticated;

-- ---------- Réserver, annuler, relancer, noter : seule porte d'entrée du client ----------
create or replace function public.pt(j jsonb) returns jsonb language plpgsql immutable as $$
begin
  if j is null or (j->>'lat') is null or (j->>'lng') is null or abs((j->>'lat')::float8) > 90 or abs((j->>'lng')::float8) > 180 then return null; end if;
  return jsonb_build_object('name', left(coalesce(j->>'name',''),160), 'lat', (j->>'lat')::float8, 'lng', (j->>'lng')::float8, 'cc', left(coalesce(j->>'cc',''),3));
end $$;

create or replace function public.save_ride(p_id text, p_data jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare r rides; me uuid := auth.uid(); pr profiles; st text := coalesce(p_data->>'status','searching'); d jsonb; tot numeric; disc numeric := 0; code text; w numeric; fee numeric; ms numeric := floor(extract(epoch from now()) * 1000);
begin
  if me is null then raise exception 'Connexion requise'; end if;
  if p_id is null or p_id !~ '^R-[A-Z0-9-]{4,24}$' then raise exception 'Identifiant invalide'; end if;
  if pg_column_size(p_data) > 20000 then raise exception 'Données trop volumineuses'; end if;
  select * into r from rides where id = p_id for update;
  if not found then
    perform pg_advisory_xact_lock(hashtext(me::text));
    select * into pr from profiles where id = me;
    if (select count(*) from rides where user_id = me and created_at > now() - interval '1 hour') >= 10 then raise exception 'Trop de réservations en une heure. Réessayez plus tard.'; end if;
    if coalesce(p_data->>'type','') not in ('course','airport','tour') or coalesce(p_data->>'cat','') not in ('business','prestige','van') then raise exception 'Course incomplète'; end if;
    d := jsonb_build_object('type', p_data->>'type', 'cat', p_data->>'cat', 'from', pt(p_data->'from'), 'to', pt(p_data->'to'),
      'airport', left(p_data->>'airport',3), 'dir', left(p_data->>'dir',4), 'flight', left(p_data->>'flight',12), 'train', left(p_data->>'train',20), 'hour', p_data->'hour',
      'pay', case when p_data->>'pay' = 'cash' then 'cash' else 'card' end, 'payMethod', left(p_data->>'payMethod',40), 'pax', least(7, greatest(1, coalesce((p_data->>'pax')::int,1))),
      'q', p_data->'q', 'prefs', p_data->'prefs', 'forName', left(p_data->>'forName',40), 'scheduled', coalesce((p_data->>'scheduled')::boolean,false),
      'when', left(p_data->>'when',60), 'whenAt', p_data->'whenAt', 'favDriver', left(p_data->>'favDriver',20), 'pair', left(p_data->>'pair',30));
    if pt(p_data->'stop') is not null then d := d || jsonb_build_object('stop', pt(p_data->'stop')); end if;
    tot := (d#>>'{q,total}')::numeric;
    if d->'from' = 'null'::jsonb or d->'to' = 'null'::jsonb or tot is null or tot > 20000 then raise exception 'Course incomplète'; end if;
    if km_between(d->'from', '{"lat":50.8466,"lng":4.3528}') > pset('maxR',300) + 1 then raise exception 'Départ hors zone'; end if;
    w := nullif(d->>'whenAt','')::numeric;
    if w is not null and (w < ms - 600000 or w > ms + 200 * 86400000::numeric) then raise exception 'Heure de prise en charge invalide'; end if;
    code := upper(nullif(trim(coalesce(p_data#>>'{q,promo}','')),''));
    if code is not null then
      disc := coalesce((d#>>'{q,disc}')::numeric,0);
      if disc <= 0 or abs(promo_amount(me, code, tot + disc) - disc) > 0.01 then raise exception 'Prix invalide (code promo)'; end if;
    end if;
    if tot < pset('min',30) then raise exception 'Montant minimum non atteint (% €)', pset('min',30); end if;
    if tot + disc < price_floor(d) then raise exception 'Prix invalide : rechargez la page et recommencez'; end if;
    d := jsonb_set(d, '{q,deposit}', to_jsonb(round(tot * 0.25, 2))) || jsonb_build_object('created', ms, 'since', ms, 'paid', false, 'cancelFee', 0, 'offerIdx', -1,
      'client', coalesce(nullif(pr.first,''),'Client'), 'phone', coalesce(pr.phone,''));
    d := d || jsonb_build_object('queue', build_queue(d));
    insert into rides (id, user_id, status, data) values (p_id, me, 'searching', d);
    insert into ride_pins (ride_id, user_id, pin) values (p_id, me, lpad(((('x' || encode(sha256((gen_random_uuid()::text)::bytea),'hex'))::text)::varchar(9)::bit(36)::bigint % 10000)::text, 4, '0'));
    if code is not null then insert into promo_uses (ride_id, code, user_id, amount) values (p_id, code, me, disc); end if;
    perform offer_next(p_id);
    return;
  end if;
  if r.user_id is distinct from me then raise exception 'Accès refusé'; end if;
  d := r.data;
  if st <> r.status then
    if st = 'cancelled' and r.status in ('searching','nodriver','accepted') then
      fee := 0; w := nullif(d->>'whenAt','')::numeric;
      if r.status = 'accepted' and (w is null or w - ms < pset('cancelH',12) * 3600000) then fee := round((d#>>'{q,total}')::numeric * pset('lateFee',50) / 100, 2); end if;
      update rides set status = 'cancelled', offer_to = null, updated_at = now(), data = d || jsonb_build_object('cancelFee', fee, 'offerTo', null, 'refund', case when fee > 0 then 'partial' else 'due' end) where id = p_id;
    elsif st = 'searching' and r.status = 'nodriver' then
      if (d#>>'{q,promo}') is not null and exists (select 1 from promo_uses where ride_id = p_id) then perform promo_amount(me, d#>>'{q,promo}', (d#>>'{q,total}')::numeric + (d#>>'{q,disc}')::numeric); end if;
      update rides set status = 'searching', updated_at = now(), data = (d - 'refund') || jsonb_build_object('queue', build_queue(d), 'offerIdx', -1) where id = p_id;
      perform offer_next(p_id);
    elsif st = 'onboard' and r.status = 'arrived' then
      update rides set status = 'onboard', updated_at = now(), data = d || jsonb_build_object('since', ms) where id = p_id;
    else raise exception 'Changement de statut refusé'; end if;
    return;
  end if;
  if r.status = 'done' and not coalesce((d->>'rated')::boolean,false) and coalesce((p_data->>'rated')::boolean,false) then
    update rides set updated_at = now(), data = d || jsonb_build_object('rated', true, 'rating', least(5, greatest(0, coalesce((p_data->>'rating')::int,0))),
      'tip', least(200, greatest(0, coalesce((p_data->>'tip')::numeric,0))), 'compl', case when jsonb_typeof(p_data->'compl') = 'array' and jsonb_array_length(p_data->'compl') <= 6 then p_data->'compl' else '[]'::jsonb end) where id = p_id;
  end if;
end $$;

-- ---------- Chauffeur : accepter ou refuser, arriver, démarrer avec le code, terminer ----------
create or replace function public.respond_ride(p_id text, p_yes boolean) returns void
language plpgsql security definer set search_path = public as $$
declare r rides; md text := my_driver_id(); dr drivers; ms numeric := floor(extract(epoch from now()) * 1000);
begin
  select * into r from rides where id = p_id for update;
  if not found or r.status <> 'searching' or r.offer_to is null or not (coalesce(r.offer_to = md, false) or is_admin()) then raise exception 'Cette course n''est plus disponible'; end if;
  if not p_yes then perform offer_next(p_id); return; end if;
  if (r.data->>'offerExp')::numeric < ms - 3000 then raise exception 'Cette course n''est plus disponible'; end if;
  select * into dr from drivers where id = r.offer_to;
  update rides set status = 'accepted', driver_id = dr.id, offer_to = null, updated_at = now(),
    data = r.data || jsonb_build_object('offerTo', null, 'since', ms, 'acceptedAt', ms, 'start', jsonb_build_object('lat',dr.lat,'lng',dr.lng), 'drv', jsonb_build_object('name',dr.name,'cat',dr.cat,'plate',dr.plate)) where id = p_id;
end $$;

create table if not exists public.invoice_seq (year int primary key, n int not null default 0);
alter table public.invoice_seq enable row level security;
revoke all on public.invoice_seq from anon, authenticated;

create or replace function public.ride_step(p_id text, p_to text, p_pin text default null) returns text
language plpgsql security definer set search_path = public as $$
declare r rides; md text := my_driver_id(); ms numeric := floor(extract(epoch from now()) * 1000); k ride_pins; y int := extract(year from (now() at time zone 'Europe/Brussels'))::int; num int; ref uuid; c text;
begin
  select * into r from rides where id = p_id for update;
  if not found or not (r.driver_id is not distinct from md and md is not null or is_admin()) then raise exception 'Accès refusé'; end if;
  if p_to = 'arrived' and r.status = 'accepted' then
    update rides set status = 'arrived', updated_at = now(), data = r.data || jsonb_build_object('since', ms, 'arrivedAt', ms) where id = p_id;
  elsif p_to = 'onboard' and r.status = 'arrived' then
    select * into k from ride_pins where ride_id = p_id;
    if k.pin is not null then
      if k.tries >= 8 then return 'locked'; end if;
      if k.pin is distinct from trim(coalesce(p_pin,'')) then update ride_pins set tries = tries + 1 where ride_id = p_id; return 'bad'; end if;
    end if;
    update rides set status = 'onboard', updated_at = now(), data = r.data || jsonb_build_object('since', ms) where id = p_id;
  elsif p_to = 'done' and r.status = 'onboard' then
    insert into invoice_seq values (y, 1) on conflict (year) do update set n = invoice_seq.n + 1 returning n into num;
    update rides set status = 'done', updated_at = now(), data = r.data || jsonb_build_object('since', ms, 'doneAt', ms, 'paid', true, 'invoice', y || '-' || lpad(num::text, 5, '0')) where id = p_id;
    -- parrainage : le parrain reçoit un bon quand son filleul a terminé sa première course
    select p.id into ref from promo_uses u join profiles p on p.ref_code = u.code where u.ride_id = p_id;
    if ref is not null then
      c := 'MERCI' || upper(substr(md5(p_id || ref::text), 1, 6));
      insert into promos (code, amount, min_total, only_user, max_uses, expires, note) values (c, pset('refA',10), 40, ref, 1, now() + interval '1 year', 'Parrainage') on conflict do nothing;
    end if;
  elsif p_to = 'noshow' and r.status = 'arrived' and ms - coalesce((r.data->>'arrivedAt')::numeric, ms) > (case when r.data->>'type' = 'airport' then 60 when coalesce(r.data->>'train','') <> '' then 30 else 15 end) * 60000 then
    update rides set status = 'cancelled', updated_at = now(), data = r.data || jsonb_build_object('noshow', true, 'cancelFee', round((r.data#>>'{q,total}')::numeric * pset('lateFee',50) / 100, 2), 'refund', 'partial') where id = p_id;
  else raise exception 'Changement de statut refusé'; end if;
  return 'ok';
end $$;

-- ---------- Candidatures : dates de validité reprises sur la fiche chauffeur ----------
create or replace function public.review_application(p_id bigint, p_accept boolean, p_note text default null, p_cat text default null, p_plate text default null, p_name text default null) returns text
language plpgsql security definer set search_path = public as $$
declare a driver_applications; did text;
begin
  if not is_admin() then raise exception 'Réservé à l''administrateur'; end if;
  select * into a from driver_applications where id = p_id for update;
  if not found then raise exception 'Candidature introuvable'; end if;
  if a.status <> 'pending' then raise exception 'Candidature déjà traitée'; end if;
  if p_accept then
    did := 'D' || a.id;
    insert into drivers (id, name, cat, plate, online, licence_until, insurance_until)
    values (did, coalesce(nullif(trim(p_name),''), a.first || ' ' || left(a.last,1) || '.'), coalesce(p_cat, a.cat), upper(coalesce(nullif(trim(p_plate),''), a.car_plate)), false, a.licence_until, a.insurance_until)
    on conflict (id) do update set name = excluded.name, cat = excluded.cat, plate = excluded.plate, licence_until = excluded.licence_until, insurance_until = excluded.insurance_until;
    update profiles set role = case when role = 'admin' then 'admin' else 'driver' end, driver_id = did where id = a.user_id;
    update driver_applications set status = 'accepted', driver_id = did, admin_note = p_note, reviewed_at = now() where id = p_id;
  else update driver_applications set status = 'refused', admin_note = p_note, reviewed_at = now() where id = p_id; end if;
  return did;
end $$;
create or replace function public.admin_driver_dates(p_driver text, p_licence date, p_insurance date) returns void
language plpgsql security definer set search_path = public as $$
begin if not is_admin() then raise exception 'Réservé à l''administrateur'; end if; update drivers set licence_until = p_licence, insurance_until = p_insurance where id = p_driver; end $$;

-- ---------- Note moyenne publique (à partir de 5 vrais avis) ----------
create or replace function public.public_rating() returns table(avg numeric, n bigint) language sql stable security definer set search_path = public as $$
  select round(avg((data->>'rating')::numeric),1), count(*) from rides where status = 'done' and coalesce((data->>'rating')::int,0) > 0 having count(*) >= 5 $$;

-- ---------- RGPD : supprimer son compte ----------
create or replace function public.delete_my_account() returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'Connexion requise'; end if;
  if exists (select 1 from profiles where id = me and role <> 'client') then raise exception 'Compte chauffeur ou administrateur : contactez Ritoova'; end if;
  if exists (select 1 from rides where user_id = me and status in ('searching','accepted','arrived','onboard')) then raise exception 'Une course est encore en cours'; end if;
  update rides set data = data - 'client' - 'phone' - 'forName' - 'prefs' - 'flight' - 'train' where user_id = me;
  delete from auth.users where id = me;
end $$;

-- ---------- Droits : rien n'est exécutable sans être connecté, sauf la note publique ----------
do $$ declare f text; begin
  foreach f in array array['save_ride(text,jsonb)','respond_ride(text,boolean)','ride_step(text,text,text)','promo_check(text,numeric)','near_driver(float8,float8,text)',
    'review_application(bigint,boolean,text,text,text,text)','admin_driver_dates(text,date,date)','delete_my_account()','pset(text,numeric)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon'; execute 'grant execute on function public.' || f || ' to authenticated'; end loop;
end $$;
grant execute on function public.near_driver(float8,float8,text) to anon;
revoke all on function public.public_rating() from public; grant execute on function public.public_rating() to anon, authenticated;
revoke insert, update, delete on public.rides from anon, authenticated;
revoke all on public.rides from anon;
revoke all on public.driver_applications from anon;

do $$ begin begin alter publication supabase_realtime add table public.settings; exception when duplicate_object then null; end; end $$;
select cron.unschedule(jobid) from cron.job where jobname = 'ritoova-offers';
select cron.schedule('ritoova-offers', '5 seconds', 'select public.advance_offers()');
select 'v2 ok' as resultat;
