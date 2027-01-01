-- Ritoova : déclenche les e-mails automatiques. À lancer SEULEMENT quand la fonction « notify » est déployée (voir README, « E-mails »).
-- Remplacer SECRET-A-CHANGER par la même valeur que HOOK_SECRET.
create extension if not exists pg_net;
create table if not exists public.app_private (k text primary key, v text not null);
alter table public.app_private enable row level security;
revoke all on public.app_private from anon, authenticated;
insert into public.app_private values ('hook_url','https://rplbywrrophucvqovaao.supabase.co/functions/v1/notify'), ('hook_secret','SECRET-A-CHANGER') on conflict (k) do update set v = excluded.v;
create or replace function public.notify_mail(ev text, ref text) returns void language plpgsql security definer set search_path = public as $$
begin perform net.http_post(url := (select v from app_private where k = 'hook_url'), body := jsonb_build_object('event', ev, 'id', ref),
  headers := jsonb_build_object('Content-Type','application/json','x-hook',(select v from app_private where k = 'hook_secret'))); exception when others then null; end $$;
revoke all on function public.notify_mail(text,text) from public, anon, authenticated;
create or replace function public.ride_mail() returns trigger language plpgsql security definer set search_path = public as $$
begin if tg_op = 'INSERT' then perform notify_mail('booked', new.id);
  elsif new.status is distinct from old.status and new.status in ('accepted','done','nodriver','cancelled') then perform notify_mail(new.status, new.id); end if; return new; end $$;
drop trigger if exists ride_mail on public.rides; create trigger ride_mail after insert or update of status on public.rides for each row execute function public.ride_mail();
create or replace function public.app_mail() returns trigger language plpgsql security definer set search_path = public as $$
begin perform notify_mail(case when tg_op = 'INSERT' then 'app_new' else 'app_' || new.status end, new.id::text); return new; end $$;
drop trigger if exists app_mail_i on public.driver_applications; create trigger app_mail_i after insert on public.driver_applications for each row execute function public.app_mail();
drop trigger if exists app_mail_u on public.driver_applications; create trigger app_mail_u after update of status on public.driver_applications for each row when (new.status is distinct from old.status) execute function public.app_mail();
