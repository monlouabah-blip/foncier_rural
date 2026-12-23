-- Enlève seulement les données fictives.
delete from foncier.parcelles where num_demande like 'DEMO-%';
delete from foncier.villages v where nom like 'Village DEMO%' and not exists (select 1 from foncier.parcelles where village_uid = v.uid);
delete from foncier.zones_sensibles where source = 'couche DEMO';
