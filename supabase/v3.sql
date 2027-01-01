-- v3 : une seule classe réservable (Business), Van VIP en attente, prix de lancement. À lancer après v2.sql. Relançable sans risque.
update public.settings set value = '{"up":22,"upEnd":0,"vanOff":1}'::jsonb || value where key = 'pricing';

create or replace function public.price_floor(d jsonb) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare bx jsonb := '{"lat":50.8466,"lng":4.3528}'; cat text := d->>'cat'; k numeric; t1 numeric := pset('t1',30); t2 numeric := pset('t2',100); rate numeric := pset('day',2);
  mult numeric := case cat when 'prestige' then 1.35 when 'van' then 1.6 else 1 end; x text := case cat when 'prestige' then 'P' when 'van' then 'V' else 'B' end; v numeric; far numeric; nr numeric; other jsonb;
  -- après la date de fin du prix de lancement, le tarif normal (+up %) s'applique
  f numeric := case when pset('upEnd',0) > 0 and extract(epoch from now()) * 1000 >= pset('upEnd',0) then 1 + pset('up',22) / 100 else 1 end;
begin
  if d->>'type' = 'tour' then return floor(case cat when 'van' then 300 else 200 end * f); end if;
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
  return greatest(pset('min',30), round(v * f * 0.97, 2) - 0.05);
end $$;
revoke all on function public.price_floor(jsonb) from public, anon, authenticated;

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
    if coalesce(p_data->>'type','') not in ('course','airport','tour') or coalesce(p_data->>'cat','') not in ('business','van') then raise exception 'Course incomplète'; end if;
    if p_data->>'cat' = 'van' and pset('vanOff',1) = 1 then raise exception 'Le Van VIP n''est pas encore disponible'; end if;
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
revoke all on function public.save_ride(text,jsonb) from public, anon; grant execute on function public.save_ride(text,jsonb) to authenticated;

select 'v3 ok' as resultat;
