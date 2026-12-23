-- Fabrique app/data/demo.js à partir de la base de test : la démo montre les vrais résultats des contrôles SQL.
-- psql -At -d base_test -f db/exporter_demo.sql > app/data/demo.js
set search_path = foncier, extensions;
select 'window.DEMO = ' || json_build_object(
  'villages', (select json_agg(v order by nom) from controle_villages v),
  'parcelles', (select json_agg(p order by num_demande) from controle_parcelles p),
  'sommets', (select json_agg(s order by num) from sommets_carte s),
  'bornes', (select json_agg(b order by num) from bornes_carte b),
  'troncons', (select json_agg(t order by sommet_debut) from troncons_village t),
  'preparations', (select json_agg(a) from preparations_carte a),
  'zones', (select json_agg(z) from zones_carte z),
  'voisins', (select json_agg(x order by x.sommet_debut) from (select v.*, l.libelle, l.signature_requise from voisins v join ref_limites l on l.code = v.nature) x)
) || ';';
