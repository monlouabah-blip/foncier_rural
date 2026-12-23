-- Enlève seulement les données fictives.
delete from public.parcelles where num_demande like 'DEMO-%';
delete from public.villages v where nom = 'Village DEMO' and not exists (select 1 from public.parcelles where village_uid = v.uid);
