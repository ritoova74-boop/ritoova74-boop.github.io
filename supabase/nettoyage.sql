-- Ritoova : retire les données de démonstration et de test. Garde le compte administrateur, les vrais chauffeurs et les tarifs.
begin;
delete from public.rides;
delete from public.drivers where id in ('d1','d2','d3');
delete from auth.users where email is distinct from 'ritoova74@gmail.com';
delete from public.invoice_seq;
commit;
select (select count(*) from public.rides) as courses, (select count(*) from public.drivers) as chauffeurs, (select string_agg(email||' ('||role||')', ', ') from public.profiles) as comptes;
