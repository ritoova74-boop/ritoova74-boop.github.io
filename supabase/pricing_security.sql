-- Ritoova : tarifs réglables par l'admin + contrôles serveur des courses.
-- À exécuter une fois dans Supabase > SQL Editor (après schema.sql, offers.sql et drivers_join.sql).

-- ---------- Réglages (tarifs, zone, annulation) ----------
create table if not exists public.settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.settings enable row level security;
drop policy if exists "réglages : lecture" on public.settings;
drop policy if exists "réglages : admin" on public.settings;
create policy "réglages : lecture" on public.settings for select to anon, authenticated using (true);
create policy "réglages : admin" on public.settings for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select on public.settings to anon, authenticated;
grant insert, update on public.settings to authenticated;
insert into public.settings (key, value)
values ('pricing', '{"day":2.0,"night":2.4,"pickup":2.95,"min":30,"radius":30,"cancelH":12,"lateFee":50}')
on conflict (key) do nothing;
do $$ begin
  begin alter publication supabase_realtime add table public.settings; exception when duplicate_object then null; end;
end $$;

-- Distance à vol d'oiseau en km entre deux points {lat,lng}
create or replace function public.km_between(a jsonb, b jsonb) returns numeric
language sql immutable as $$
  select (2 * 6371 * asin(sqrt(
    power(sin(radians((b->>'lat')::float8 - (a->>'lat')::float8) / 2), 2) +
    cos(radians((a->>'lat')::float8)) * cos(radians((b->>'lat')::float8)) *
    power(sin(radians((b->>'lng')::float8 - (a->>'lng')::float8) / 2), 2))))::numeric
$$;

-- ---------- Courses : le serveur vérifie tout ----------
create or replace function public.save_ride(p_id text, p_data jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare r public.rides; me uuid := auth.uid(); md text := public.my_driver_id(); adm boolean := public.is_admin();
        st text := coalesce(p_data->>'status','searching'); drv text := nullif(p_data->>'driver','');
        s jsonb; tot numeric; typ text; wa numeric; fee numeric; nowms numeric := extract(epoch from now()) * 1000;
        locked jsonb;
begin
  if me is null then raise exception 'Connexion requise'; end if;
  if p_id is null or p_id !~ '^R-[A-Z0-9-]{4,24}$' then raise exception 'Identifiant invalide'; end if;
  if pg_column_size(p_data) > 20000 then raise exception 'Données trop volumineuses'; end if;
  select value into s from public.settings where key = 'pricing';
  s := coalesce(s, '{}'::jsonb);
  select * into r from public.rides where id = p_id;
  if not found then
    -- nouvelle course : contrôles du prix minimum, de la zone et de l'heure
    if st not in ('searching','nodriver') then raise exception 'Nouvelle course invalide'; end if;
    typ := coalesce(p_data->>'type', 'course');
    if typ not in ('course','airport','tour') then raise exception 'Type de course invalide'; end if;
    if p_data#>>'{from,lat}' is null or p_data#>>'{to,lat}' is null or p_data#>>'{q,total}' is null then raise exception 'Course incomplète'; end if;
    tot := (p_data#>>'{q,total}')::numeric;
    if tot < coalesce((s->>'min')::numeric, 30) then raise exception 'Montant minimum non atteint (%)', coalesce((s->>'min')::numeric, 30); end if;
    if not (typ = 'airport' and p_data->>'dir' = 'from')
       and public.km_between(p_data->'from', '{"lat":50.8466,"lng":4.3528}'::jsonb) > coalesce((s->>'radius')::numeric, 30) + 1 then
      raise exception 'Départ hors zone';
    end if;
    if typ = 'course' and tot < public.km_between(p_data->'from', p_data->'to') * coalesce((s->>'day')::numeric, 2) * 0.8 then
      raise exception 'Prix invalide';
    end if;
    wa := nullif(p_data->>'whenAt', '')::numeric;
    if wa is not null and (wa < nowms - 600000 or wa > nowms + 200 * 86400000::numeric) then raise exception 'Heure de prise en charge invalide'; end if;
    insert into public.rides (id, user_id, driver_id, offer_to, status, data)
    values (p_id, me, null, nullif(p_data->>'offerTo',''), st,
            p_data || jsonb_build_object('driver', null, 'cancelFee', 0, 'paid', false, 'createdAt', nowms));
    return;
  end if;
  -- ce que ni le client ni le chauffeur ne peuvent modifier après la réservation
  locked := jsonb_build_object('q', r.data->'q', 'from', r.data->'from', 'to', r.data->'to', 'type', r.data->'type',
            'cat', r.data->'cat', 'whenAt', r.data->'whenAt', 'when', r.data->'when', 'user', r.data->'user',
            'pin', r.data->'pin', 'pay', r.data->'pay', 'createdAt', r.data->'createdAt');
  if not adm then
    if md is not null and (r.driver_id = md or r.offer_to = md) then
      -- chauffeur : accepte pour lui-même, refuse, ou fait avancer sa course
      if drv is not null and drv <> md then raise exception 'Chauffeur invalide'; end if;
      if st = 'cancelled' then raise exception 'Changement de statut refusé'; end if;
      p_data := p_data || locked || jsonb_build_object('cancelFee', coalesce(r.data->'cancelFee', '0'::jsonb));
    elsif r.user_id = me then
      -- client : ne choisit jamais le chauffeur ; annule, relance la recherche ou confirme être monté
      drv := r.driver_id;
      if st <> r.status and not (st in ('searching','nodriver','cancelled') and r.status in ('searching','nodriver','accepted'))
         and not (st = 'onboard' and r.status in ('accepted','arrived')) then
        raise exception 'Changement de statut refusé';
      end if;
      fee := coalesce((r.data->>'cancelFee')::numeric, 0);
      if st = 'cancelled' and r.status <> 'cancelled' then
        fee := 0;
        if r.status in ('accepted','arrived') then
          wa := nullif(r.data->>'whenAt', '')::numeric;
          if wa is null or wa - nowms < coalesce((s->>'cancelH')::numeric, 12) * 3600000 then
            fee := round((r.data#>>'{q,total}')::numeric * coalesce((s->>'lateFee')::numeric, 50) / 100, 2);
          end if;
        end if;
      end if;
      p_data := p_data || locked || jsonb_build_object('driver', to_jsonb(r.driver_id), 'cancelFee', fee,
                'paid', coalesce(r.data->'paid', 'false'::jsonb));
    else raise exception 'Accès refusé';
    end if;
  end if;
  update public.rides set data = p_data, status = st, driver_id = drv, offer_to = nullif(p_data->>'offerTo',''), updated_at = now()
  where id = p_id;
end $$;
revoke all on function public.save_ride(text, jsonb) from public, anon;
grant execute on function public.save_ride(text, jsonb) to authenticated;
revoke all on function public.km_between(jsonb, jsonb) from public, anon;
grant execute on function public.km_between(jsonb, jsonb) to authenticated;

-- ---------- Profils : limites de taille (protection contre les abus) ----------
do $$ begin
  begin alter table public.profiles add constraint profiles_len check (char_length(coalesce(first,'')) <= 60 and char_length(coalesce(last,'')) <= 60 and char_length(coalesce(phone,'')) <= 30 and char_length(coalesce(address,'')) <= 160); exception when duplicate_object then null; end;
end $$;
