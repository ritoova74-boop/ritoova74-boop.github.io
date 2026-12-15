-- Ritoova : candidatures chauffeurs (devenir chauffeur) et validation par l'administrateur
-- Le candidat doit avoir un compte. Ses documents vont dans un espace privé (bucket driver-docs) :
-- lui seul et l'administrateur peuvent les lire. Seul l'administrateur peut accepter, refuser ou retirer un chauffeur.

create table if not exists public.driver_applications (
  id bigserial primary key,
  user_id uuid not null references auth.users on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','refused')),
  first text not null, last text not null, birth date, address text not null, phone text not null, email text not null,
  licence_no text not null, licence_region text not null default 'Bruxelles', driving_licence_no text not null,
  car_make text not null, car_model text not null, car_year int, car_plate text not null, car_color text, cat text not null default 'business' check (cat in ('business','prestige','van')),
  languages text, experience text,
  docs jsonb not null default '{}'::jsonb,
  admin_note text, driver_id text,
  created_at timestamptz not null default now(), reviewed_at timestamptz
);
create unique index if not exists one_pending_application on public.driver_applications(user_id) where status = 'pending';
alter table public.driver_applications enable row level security;
drop policy if exists "candidature : la sienne ou admin" on public.driver_applications;
create policy "candidature : la sienne ou admin" on public.driver_applications for select to authenticated using (user_id = auth.uid() or public.is_admin());
drop policy if exists "candidature : déposer la sienne" on public.driver_applications;
create policy "candidature : déposer la sienne" on public.driver_applications for insert to authenticated
  with check (user_id = auth.uid() and status = 'pending' and admin_note is null and driver_id is null and reviewed_at is null);
grant select, insert on public.driver_applications to authenticated;
grant usage, select on sequence public.driver_applications_id_seq to authenticated;

-- Documents privés
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('driver-docs','driver-docs', false, 10485760, array['image/jpeg','image/png','image/webp','image/heic','application/pdf'])
on conflict (id) do update set public = false, file_size_limit = 10485760, allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists "docs chauffeur : déposer les siens" on storage.objects;
create policy "docs chauffeur : déposer les siens" on storage.objects for insert to authenticated
  with check (bucket_id = 'driver-docs' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "docs chauffeur : lire les siens ou admin" on storage.objects;
create policy "docs chauffeur : lire les siens ou admin" on storage.objects for select to authenticated
  using (bucket_id = 'driver-docs' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

-- Décision de l'administrateur
create or replace function public.review_application(p_id bigint, p_accept boolean, p_note text default null,
  p_cat text default null, p_plate text default null, p_name text default null) returns text
language plpgsql security definer set search_path = public as $$
declare a public.driver_applications; did text;
begin
  if not public.is_admin() then raise exception 'Réservé à l''administrateur'; end if;
  select * into a from driver_applications where id = p_id for update;
  if not found then raise exception 'Candidature introuvable'; end if;
  if a.status <> 'pending' then raise exception 'Candidature déjà traitée'; end if;
  if p_accept then
    did := 'D' || a.id;
    insert into drivers (id, name, cat, plate, online)
    values (did, coalesce(nullif(trim(p_name),''), a.first || ' ' || left(a.last,1) || '.'), coalesce(p_cat, a.cat), upper(coalesce(nullif(trim(p_plate),''), a.car_plate)), false)
    on conflict (id) do update set name = excluded.name, cat = excluded.cat, plate = excluded.plate;
    update profiles set role = 'driver', driver_id = did where id = a.user_id and role <> 'admin';
    update driver_applications set status = 'accepted', driver_id = did, admin_note = p_note, reviewed_at = now() where id = p_id;
  else
    update driver_applications set status = 'refused', admin_note = p_note, reviewed_at = now() where id = p_id;
  end if;
  return did;
end $$;
revoke all on function public.review_application(bigint, boolean, text, text, text, text) from public, anon;
grant execute on function public.review_application(bigint, boolean, text, text, text, text) to authenticated;

-- Retirer l'accès d'un chauffeur (il redevient client, sa voiture est mise hors service)
create or replace function public.revoke_driver(p_driver text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Réservé à l''administrateur'; end if;
  update profiles set role = 'client', driver_id = null where driver_id = p_driver and role = 'driver';
  update drivers set online = false where id = p_driver;
end $$;
revoke all on function public.revoke_driver(text) from public, anon;
grant execute on function public.revoke_driver(text) to authenticated;

-- Liste des comptes chauffeurs pour l'admin (e-mail et chauffeur lié)
create or replace function public.admin_driver_accounts() returns table(driver_id text, email text, first text, last text, role text)
language sql stable security definer set search_path = public as $$
  select driver_id, email, first, last, role from profiles where public.is_admin() and driver_id is not null $$;
revoke all on function public.admin_driver_accounts() from public, anon;
grant execute on function public.admin_driver_accounts() to authenticated;

do $$ begin
  begin alter publication supabase_realtime add table public.driver_applications; exception when duplicate_object then null; end;
end $$;
select 'ok' as resultat;
