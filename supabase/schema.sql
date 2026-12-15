-- Ritoova : base de données Supabase (à exécuter une fois dans SQL Editor)
-- Comptes : auth.users (Supabase) + public.profiles
-- Courses : public.rides (le détail de la course est dans data, en JSON)
-- Chauffeurs : public.drivers (position, classe, plaque)
-- Sécurité : Row Level Security partout, écritures sur les courses uniquement par fonctions contrôlées.

-- ---------- Profils ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  email text,
  first text default '',
  last text default '',
  address text default '',
  phone text default '',
  role text not null default 'client' check (role in ('client','driver','admin')),
  driver_id text,
  terms_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;

-- Profil créé automatiquement à l'inscription, avec les infos du formulaire
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, first, last, address, phone, terms_at)
  values (new.id, new.email,
          coalesce(new.raw_user_meta_data->>'first',''), coalesce(new.raw_user_meta_data->>'last',''),
          coalesce(new.raw_user_meta_data->>'address',''), coalesce(new.raw_user_meta_data->>'phone',''),
          case when new.raw_user_meta_data ? 'terms' then now() end)
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin') $$;
create or replace function public.my_driver_id() returns text
language sql stable security definer set search_path = public as $$
  select driver_id from profiles where id = auth.uid() and role in ('driver','admin') $$;

drop policy if exists "profil : lire le sien" on public.profiles;
create policy "profil : lire le sien" on public.profiles for select to authenticated using (id = auth.uid() or public.is_admin());
-- Le client ne peut modifier que ses coordonnées, jamais son rôle
drop policy if exists "profil : modifier le sien" on public.profiles;
create policy "profil : modifier le sien" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
revoke update on public.profiles from authenticated;
grant select on public.profiles to authenticated;
grant update (first, last, address, phone, terms_at) on public.profiles to authenticated;

-- ---------- Chauffeurs ----------
create table if not exists public.drivers (
  id text primary key,
  name text not null,
  cat text not null check (cat in ('business','prestige','van')),
  plate text not null default '',
  online boolean not null default false,
  lat double precision,
  lng double precision,
  heading real default 0,
  updated_at timestamptz not null default now()
);
alter table public.drivers enable row level security;
drop policy if exists "chauffeurs : visibles" on public.drivers;
create policy "chauffeurs : visibles" on public.drivers for select to anon, authenticated using (true);
drop policy if exists "chauffeur : sa position" on public.drivers;
create policy "chauffeur : sa position" on public.drivers for update to authenticated
  using (id = public.my_driver_id() or public.is_admin()) with check (id = public.my_driver_id() or public.is_admin());
drop policy if exists "admin : gérer chauffeurs" on public.drivers;
create policy "admin : gérer chauffeurs" on public.drivers for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select on public.drivers to anon, authenticated;
grant insert, update, delete on public.drivers to authenticated;

-- Flotte de départ (à adapter dans Admin ou ici)
insert into public.drivers (id, name, cat, plate, online, lat, lng) values
  ('d1','Karim B.','business','1-ABC-123',true,50.8456,4.3571),
  ('d2','Sofie V.','prestige','1-DEF-456',true,50.8270,4.3640),
  ('d3','Marc D.','van','1-GHI-789',true,50.8900,4.4700)
on conflict (id) do nothing;

-- ---------- Courses ----------
create table if not exists public.rides (
  id text primary key,
  user_id uuid references auth.users on delete set null,
  driver_id text references public.drivers(id) on delete set null,
  offer_to text,
  status text not null default 'searching',
  data jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists rides_user on public.rides(user_id);
create index if not exists rides_driver on public.rides(driver_id);
create index if not exists rides_offer on public.rides(offer_to);
alter table public.rides enable row level security;
drop policy if exists "courses : visibles par les concernés" on public.rides;
create policy "courses : visibles par les concernés" on public.rides for select to authenticated
  using (user_id = auth.uid() or driver_id = public.my_driver_id() or offer_to = public.my_driver_id() or public.is_admin());
grant select on public.rides to authenticated;
-- Pas d'insert/update direct : uniquement par la fonction save_ride ci-dessous

create or replace function public.save_ride(p_id text, p_data jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare r public.rides; me uuid := auth.uid(); md text := public.my_driver_id(); adm boolean := public.is_admin();
        st text := coalesce(p_data->>'status','searching'); drv text := nullif(p_data->>'driver','');
begin
  if me is null then raise exception 'Connexion requise'; end if;
  if p_id is null or p_id !~ '^R-[A-Z0-9-]{4,24}$' then raise exception 'Identifiant invalide'; end if;
  select * into r from public.rides where id = p_id;
  if not found then
    if st not in ('searching','nodriver') then raise exception 'Nouvelle course invalide'; end if;
    insert into public.rides (id, user_id, driver_id, offer_to, status, data)
    values (p_id, me, null, nullif(p_data->>'offerTo',''), st, jsonb_set(p_data, '{driver}', 'null'::jsonb));
    return;
  end if;
  if not adm then
    if md is not null and (r.driver_id = md or r.offer_to = md) then
      -- chauffeur : accepte pour lui-même, refuse, ou fait avancer sa course
      if drv is not null and drv <> md then raise exception 'Chauffeur invalide'; end if;
    elsif r.user_id = me then
      -- client : ne choisit jamais le chauffeur ; annule, relance la recherche ou confirme être monté
      drv := r.driver_id; p_data := jsonb_set(p_data, '{driver}', coalesce(to_jsonb(r.driver_id), 'null'::jsonb));
      if st <> r.status and not (st in ('searching','nodriver','cancelled') and r.status in ('searching','nodriver','accepted'))
         and not (st = 'onboard' and r.status in ('accepted','arrived')) then
        raise exception 'Changement de statut refusé';
      end if;
    else raise exception 'Accès refusé';
    end if;
  end if;
  update public.rides set data = p_data, status = st, driver_id = drv, offer_to = nullif(p_data->>'offerTo',''), updated_at = now()
  where id = p_id;
end $$;
revoke all on function public.save_ride(text, jsonb) from public, anon;
grant execute on function public.save_ride(text, jsonb) to authenticated;

-- ---------- Temps réel ----------
do $$ begin
  begin alter publication supabase_realtime add table public.rides; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.drivers; exception when duplicate_object then null; end;
end $$;

-- ---------- Donner le rôle admin à un compte (après son inscription) ----------
-- update public.profiles set role = 'admin', driver_id = null where email = 'ADRESSE-ADMIN';
-- ---------- Lier un compte chauffeur à une voiture ----------
-- update public.profiles set role = 'driver', driver_id = 'd1' where email = 'ADRESSE-CHAUFFEUR';
