-- Ritoova : relance automatique des offres aux chauffeurs, côté serveur (toutes les 5 secondes)
-- Une demande non acceptée en 20 s passe au chauffeur suivant de la file, même si le client a fermé le site.
-- Les chauffeurs hors service ou déjà en course sont sautés.
create extension if not exists pg_cron;

create or replace function public.driver_free(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select online from drivers where id = p), false)
     and not exists (select 1 from rides where driver_id = p and status in ('accepted','arrived','onboard')) $$;

create or replace function public.advance_offers() returns integer
language plpgsql security definer set search_path = public as $$
declare r record; q jsonb; i int; nxt text; now_ms bigint := (extract(epoch from now())*1000)::bigint; n int := 0; d jsonb;
begin
  for r in select * from rides where status = 'searching' and offer_to is not null
           and ( coalesce((data->>'offerExp')::bigint,0) < now_ms or not public.driver_free(offer_to) )
           for update skip locked loop
    q := coalesce(r.data->'queue','[]'::jsonb); i := coalesce((r.data->>'offerIdx')::int,0); nxt := null;
    loop
      i := i + 1;
      exit when i >= jsonb_array_length(q);
      if public.driver_free(q->>i) then nxt := q->>i; exit; end if;
    end loop;
    if nxt is null then
      d := r.data || jsonb_build_object('status','nodriver','offerTo',null,'offerIdx',i);
      update rides set data = d, status = 'nodriver', offer_to = null, updated_at = now() where id = r.id;
    else
      d := r.data || jsonb_build_object('offerTo',nxt,'offerIdx',i,'offerExp',now_ms + 20000);
      update rides set data = d, offer_to = nxt, updated_at = now() where id = r.id;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.advance_offers() from public, anon, authenticated;
revoke all on function public.driver_free(text) from public, anon;

select cron.unschedule(jobid) from cron.job where jobname = 'ritoova-offers';
select cron.schedule('ritoova-offers', '5 seconds', 'select public.advance_offers()');
select jobname, schedule, active from cron.job where jobname = 'ritoova-offers';
