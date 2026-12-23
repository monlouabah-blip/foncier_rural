-- Tests des contrôles et des droits. Tout est annulé à la fin (rollback). Base de TEST seulement.
begin;
set local search_path = foncier, extensions;
create function pg_temp.a(num text, morceau text) returns boolean language sql as
$$ select exists (select 1 from motifs_parcelle((select uid from parcelles where num_demande = num)) f where f.texte like '%' || morceau || '%') $$;
create function pg_temp.nb(num text) returns bigint language sql as
$$ select count(*) from motifs_parcelle((select uid from parcelles where num_demande = num)) $$;
create function pg_temp.u(num text) returns uuid language sql as $$ select uid from parcelles where num_demande = num $$;

-- 1. Les données de démo : les bonnes passent, chaque erreur est trouvée, et rien de plus
do $$ begin
  assert pg_temp.nb('DEMO-0001') = 0, 'DEMO-0001 devrait être bonne';
  assert pg_temp.nb('DEMO-0002') = 0, 'DEMO-0002 devrait être bonne';
  assert pg_temp.nb('DEMO-0003') = 4 and pg_temp.a('DEMO-0003','m de l''eau (Rivière DEMO)') and pg_temp.a('DEMO-0003','3 borne(s)') and pg_temp.a('DEMO-0003','changement de voisin : S5') and pg_temp.a('DEMO-0003','S4 (310 cm)'), '0003';
  assert pg_temp.nb('DEMO-0004') = 1 and pg_temp.a('DEMO-0004','Borne sans photo : S3'), '0004';
  assert pg_temp.nb('DEMO-0005') = 2 and pg_temp.a('DEMO-0005','Chevauche la parcelle DEMO-0006') and pg_temp.a('DEMO-0005','mal raccordée avec la parcelle DEMO-0008'), '0005';
  assert pg_temp.nb('DEMO-0006') = 1 and pg_temp.a('DEMO-0006','Chevauche la parcelle DEMO-0005'), '0006';
  assert pg_temp.nb('DEMO-0007') = 2 and pg_temp.a('DEMO-0007','12,5 m de l''axe d''une route (Route DEMO)') and pg_temp.a('DEMO-0007','n''a pas signé'), '0007';
  assert pg_temp.nb('DEMO-0008') = 1 and pg_temp.a('DEMO-0008','mal raccordée'), '0008';
  assert pg_temp.nb('DEMO-0009') = 2 and pg_temp.a('DEMO-0009','14/10/2019') and pg_temp.a('DEMO-0009','pièce d''identité'), '0009';
  assert pg_temp.nb('DEMO-0010') = 5 and pg_temp.a('DEMO-0010','dans la forêt classée DEMO') and pg_temp.a('DEMO-0010','hors du territoire') and pg_temp.a('DEMO-0010','piste') and pg_temp.a('DEMO-0010','loin') and pg_temp.a('DEMO-0010','trop rapide'), '0010';
end $$;

-- 2. Les autres contrôles, un par un, sur une bonne parcelle
do $$ declare u uuid := pg_temp.u('DEMO-0002'); w voisins; begin
  update parcelles set date_constat = null, ota = ' ', point_rattachement = null, litige = true, litige_detail = 'héritage', superficie_declaree_ha = 40 where uid = u;
  assert pg_temp.a('DEMO-0002','PV de constat') and pg_temp.a('DEMO-0002','agréé') and pg_temp.a('DEMO-0002','rattachement') and pg_temp.a('DEMO-0002','Litige signalé : héritage') and pg_temp.a('DEMO-0002','déclarée 40 ha'), 'dossier';
  update parcelles set mode_acces = 'DON' where uid = u;                              assert pg_temp.a('DEMO-0002','Date de la cession'), 'cession sans date';
  update parcelles set date_cession = '2019-10-14' where uid = u;                     assert not pg_temp.a('DEMO-0002','ession'), 'cession du jour même acceptée';
  update parcelles set date_cession = '2019-10-15' where uid = u;                     assert pg_temp.a('DEMO-0002','14/10/2019'), 'cession le lendemain';
  update parcelles set cession_avec_cf = true where uid = u;                          assert not pg_temp.a('DEMO-0002','14/10/2019'), 'cession avec CF';
  update sommets set precision_cm = 99 where parcelle_uid = u and num = 1;            assert not pg_temp.a('DEMO-0002','Précision'), '99 cm accepté';
  update sommets set precision_cm = 100 where parcelle_uid = u and num = 1;           assert pg_temp.a('DEMO-0002','S1 (100 cm)'), '100 cm refusé';
  update sommets set precision_cm = 200 where parcelle_uid = u and num = 2;           assert not pg_temp.a('DEMO-0002','S2 ('), 'NB 200 cm accepté';
  update sommets set precision_cm = null where parcelle_uid = u and num = 2;          assert pg_temp.a('DEMO-0002','non renseignée : S2'), 'précision vide';
  update sommets set gps_lon = null where parcelle_uid = u and num = 2;               assert pg_temp.a('DEMO-0002','Position de l''agent absente'), 'agent absent';
  delete from voisins where parcelle_uid = u and sommet_debut = 3;                    assert pg_temp.a('DEMO-0002','tour de la parcelle'), 'tronçon manquant';
  update voisins set sommet_fin = 6 where parcelle_uid = u and sommet_debut = 1;      assert pg_temp.a('DEMO-0002','tour de la parcelle'), 'tronçon en double';
  update voisins set nom = ' ' where parcelle_uid = u and nature = 'COURS_EAU';       assert pg_temp.a('DEMO-0002','Nom manquant'), 'cours d''eau sans nom';
  -- Mauvais sens, puis croisement, puis trop peu de sommets
  update sommets set num = 9 - num where parcelle_uid = u;                            assert pg_temp.a('DEMO-0002','mauvais sens'), 'sens';
  update sommets set num = case num when 1 then 4 when 4 then 1 else num end where parcelle_uid = u; assert pg_temp.a('DEMO-0002','se croise'), 'croisement';
  delete from sommets where parcelle_uid = u and num > 2;                             assert pg_temp.a('DEMO-0002','incomplète : 2'), 'incomplète';
  assert (select geom is null from parcelles where uid = u), 'geom non remise à vide';
end $$;
-- Une parcelle à 60 sommets doit avoir 6 bornes, pas 4
insert into parcelles (num_demande, village_uid, demandeur, type_cf, mode_acces, agent)
  select 'T-60', uid, 'x', 'INDIVIDUEL', 'HERITAGE', 'Agent 1' from villages where nom = 'Village DEMO';
insert into sommets (parcelle_uid, num, type_sommet, geom)
  select pg_temp.u('T-60'), i, case when i <= 5 then 'BL' else 'NB' end,
         st_setsrid(st_makepoint(-5.35 + 0.001 * sin(i * pi() / 30), 6.80 + 0.001 * cos(i * pi() / 30)), 4326) from generate_series(1, 60) i;
do $$ begin assert pg_temp.a('T-60','5 borne(s), il en faut au moins 6'), 'un dixième'; end $$;

-- 3. Les droits
insert into auth.users (id, email) values ('aaaaaaaa-0000-0000-0000-000000000001','chef@test'), ('aaaaaaaa-0000-0000-0000-000000000002','a@test'),
  ('aaaaaaaa-0000-0000-0000-000000000003','inconnu@test'), ('aaaaaaaa-0000-0000-0000-000000000004','ancien@test');
update profils set role = 'chef', nom = 'Chef Test' where email = 'chef@test';
update profils set agent = 'Agent 1' where email = 'a@test';
update profils set agent = 'Agent 1', actif = false where email = 'ancien@test';

set local role authenticated;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  assert (select count(*) from controle_parcelles where agent <> 'Agent 1') = 0 and (select count(*) from controle_parcelles) = 5, 'A voit trop ou trop peu';
  assert (select count(*) from sommets s where not exists (select 1 from parcelles p where p.uid = s.parcelle_uid)) = 0, 'A voit les sommets de B';
  update parcelles set validation = 'VALIDEE', commentaire_chef = 'x'; assert not found, 'A valide';
  update regles_controle set bornes_min = 0; assert not found, 'A change les règles';
  begin update parcelles set agent = 'Agent 2'; raise exception 'KO agent'; exception when insufficient_privilege then null; end;
  update profils set role = 'chef'; assert not found, 'A se donne le rôle chef';
  begin update profils set user_id = gen_random_uuid(); raise exception 'KO compte'; exception when insufficient_privilege then null; end;
  begin delete from parcelles; raise exception 'KO suppression'; exception when insufficient_privilege then null; end;
  begin perform recalculer_parcelle(gen_random_uuid()); raise exception 'KO fonction'; exception when insufficient_privilege then null; end;
end $$;
set local role postgres; create temp table cible as select uid from parcelles where num_demande = 'DEMO-0005'; grant select on cible to authenticated;
set local role authenticated;
do $$ begin
  assert (select count(*) from motifs_parcelle((select uid from cible))) = 0, 'A lit les contrôles de B avec son identifiant';
  assert (select count(*) from journal_decisions) = 0, 'A lit le journal';
end $$;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$ begin assert (select count(*) from controle_parcelles) = 0 and (select count(*) from villages) = 0, 'compte non relié'; end $$;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000004';
do $$ begin assert (select count(*) from controle_parcelles) = 0, 'compte désactivé'; end $$;
set local role anon; set local request.jwt.claim.sub = '';
do $$ begin
  begin perform 1 from foncier.parcelles; raise exception 'KO anon'; exception when insufficient_privilege then null; end;
  begin perform 1 from foncier.controle_parcelles; raise exception 'KO anon vue'; exception when insufficient_privilege then null; end;
  begin perform foncier.motifs_parcelle(gen_random_uuid()); raise exception 'KO anon fonction'; exception when insufficient_privilege then null; end;
end $$;

-- 4. La décision du chef
set local role authenticated; set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  begin update parcelles set validation = 'REJETEE', commentaire_chef = null where num_demande = 'DEMO-0004'; raise exception 'KO rejet sans commentaire'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin update parcelles set validation = 'VALIDEE', commentaire_chef = ' ' where num_demande = 'DEMO-0006'; raise exception 'KO validation d''une erreur'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  update parcelles set validation = 'VALIDEE', commentaire_chef = null where num_demande = 'DEMO-0004';
  assert (select valide_par = 'Chef Test' and valide_le is not null from parcelles where num_demande = 'DEMO-0004'), 'signature du chef';
  update parcelles set validation = 'REJETEE', commentaire_chef = 'à refaire' where num_demande = 'DEMO-0006';
  assert (select count(*) from journal_decisions where par = 'Chef Test') = 2, 'journal';
end $$;

-- 5. QField : saisir, corriger, jamais décider
set local role qfield_cadastre;
do $$ declare u uuid := gen_random_uuid(); begin
  insert into parcelles (uid, num_demande, village_uid, demandeur, type_cf, mode_acces, agent, validation, valide_par)
    select u, 'T-QF', uid, 'x', 'INDIVIDUEL', 'HERITAGE', 'Agent 1', 'VALIDEE', 'faux chef' from villages where nom = 'Village DEMO';
  assert (select validation = 'A_CONTROLER' and valide_par is null from parcelles where uid = u), 'QField a validé';
  insert into sommets (parcelle_uid, num, type_sommet, geom) select u, i, 'BL', st_setsrid(st_makepoint(-5.36 + (i % 2) * 0.001, 6.80 + (i / 2) * 0.001), 4326) from generate_series(1,3) i;
  assert (select geom is not null from parcelles where uid = u), 'limite non calculée';
  begin update parcelles set validation = 'VALIDEE' where uid = u; raise exception 'KO décision'; exception when insufficient_privilege then null; end;
  begin delete from parcelles; raise exception 'KO suppression'; exception when insufficient_privilege then null; end;
  -- Deux agents hors ligne, même numéro : rien n'est perdu, c'est signalé (vérifié plus bas)
  insert into parcelles (num_demande, village_uid, demandeur, type_cf, mode_acces, agent, litige, cession_avec_cf, validation, recu_le) select 't-qf ', uid, 'y','INDIVIDUEL','HERITAGE','Agent 2', null, null, null, null from villages where nom = 'Village DEMO';
  insert into sommets (uid, parcelle_uid, num, type_sommet, type_leve, geom) select null, u, 3, 'BL', null, st_setsrid(st_makepoint(-5.3595, 6.8015), 4326);
  update sommets set precision_cm = 12 where parcelle_uid = (select uid from parcelles where num_demande = 'DEMO-0004') and num = 1;
  assert (select validation = 'A_CONTROLER' from parcelles where num_demande = 'DEMO-0004'), 'décision gardée malgré un changement';
end $$;
set local role postgres; set local request.jwt.claim.sub = '';
do $$ begin
  assert pg_temp.a('T-QF', 'déjà utilisé') and pg_temp.a('t-qf ', 'déjà utilisé'), 'numéro en double non signalé';
  assert pg_temp.a('T-QF', 'utilisé deux fois : S3'), 'sommet en double non signalé';
end $$;

-- 5 bis. La limite du village, levée sur le terrain
create function pg_temp.v(village text, morceau text) returns boolean language sql as
$$ select exists (select 1 from motifs_village((select uid from villages where nom = village)) f where f.texte like '%' || morceau || '%') $$;
do $$ declare u uuid := (select uid from villages where nom = 'Village DEMO'); w uuid := (select uid from villages where nom = 'Village DEMO 2'); begin
  assert (select count(*) from motifs_village(u)) = 0, 'Village DEMO devrait être bon';
  assert (select count(*) from motifs_village(w)) = 5 and pg_temp.v('Village DEMO 2', 'dans la forêt classée DEMO') and pg_temp.v('Village DEMO 2', 'B7 à B8 (711 m)') and pg_temp.v('Village DEMO 2', 'Désaccord avec Village Nord DEMO (B5 à B7)')
     and pg_temp.v('Village DEMO 2', 'PV de constat non signé (B5 à B7)') and pg_temp.v('Village DEMO 2', 'Borne sans photo : B6'),
     (select string_agg(texte, ' / ') from motifs_village(w));
  assert (select controle from controle_villages where uid = u) = 'OK' and (select controle from controle_villages where uid = w) = 'A_CORRIGER', 'état des villages';
  -- Une borne change : la validation tombe, et les parcelles du village le signalent
  update sommets_village set precision_cm = 150 where village_uid = u and num = 3;
  assert (select validation = 'A_CONTROLER' and valide_par is null from villages where uid = u), 'validation gardée';
  assert pg_temp.v('Village DEMO', 'Précision insuffisante : B3 (150 cm)') and pg_temp.a('DEMO-0001', 'pas encore validée'), 'suite';
  update sommets_village set type_sommet = 'BT2', precision_cm = null, point_rattachement = ' ' where village_uid = u and num = 3;
  assert pg_temp.v('Village DEMO', 'témoin') and pg_temp.v('Village DEMO', 'non renseignée : B3') and pg_temp.v('Village DEMO', 'rattachement géodésique manquant : B3'), 'borne témoin';
  update sommets_village set geom = st_translate(geom, 0.002, 0) where village_uid = u and num = 11;
  assert pg_temp.v('Village DEMO', 'Empiète sur le village Village DEMO 2') and pg_temp.v('Village DEMO', 'Agent loin de 1 borne'), 'empiètement';
  update troncons_village set accord = 'ABSENT', nom = null where village_uid = u and sommet_debut = 1;
  assert pg_temp.v('Village DEMO', 'n''était pas là') and pg_temp.v('Village DEMO', 'Nom du voisin manquant'), 'absent';
  delete from troncons_village where village_uid = u and sommet_debut = 5; assert pg_temp.v('Village DEMO', 'pas complet'), 'tour';
  update sommets_village set num = 4 where village_uid = u and num = 3; assert pg_temp.v('Village DEMO', 'deux fois : B4') and pg_temp.v('Village DEMO', 'manquant : 3'), 'numéros';
  update sommets_village set num = 17 - num where village_uid = w; assert pg_temp.v('Village DEMO 2', 'mauvais sens'), 'sens';
  delete from sommets_village where village_uid = u and num > 2; assert pg_temp.v('Village DEMO', 'incomplète : 2') and (select geom is null from villages where uid = u), 'incomplète';
end $$;
set local role qfield_cadastre;
do $$ declare u uuid := (select uid from villages where nom = 'Village DEMO'); begin
  insert into sommets_village (uid, village_uid, num, type_sommet, type_leve, agent, geom) values (null, u, 9, 'BL', null, 'Agent 1', st_setsrid(st_makepoint(-5.31, 6.90), 4326));
  insert into troncons_village (village_uid, sommet_debut, sommet_fin, nature, nom, accord, pv_signe) values (u, 1, 9, 'VILLAGE', 'x', null, null);
  assert (select geom is not null and limite_source = 'LEVE' from villages where uid = u), 'limite du village non calculée';
  begin update villages set validation = 'VALIDEE'; raise exception 'KO décision'; exception when insufficient_privilege then null; end;
  begin insert into villages (region, departement, sous_prefecture, nom) values ('a','b','c','d'); raise exception 'KO ajout'; exception when insufficient_privilege then null; end;
end $$;
set local role authenticated; set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$ begin assert (select count(*) from sommets_village) + (select count(*) from troncons_village) + (select count(*) from controle_villages) = 0, 'compte non relié : village'; end $$;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  assert (select count(*) from controle_villages) = 3 and (select count(*) from preparations_carte) = 1, 'agent : villages';
  update villages set validation = 'VALIDEE', commentaire_chef = 'x'; assert not found, 'un agent valide un village';
  begin update villages set geom = null; raise exception 'KO geom'; exception when insufficient_privilege then null; end;
  begin insert into sommets_village (village_uid, num, type_sommet, agent, geom) select uid, 99, 'BL', 'x', geom from sommets_village; raise exception 'KO ajout'; exception when insufficient_privilege then null; end;
end $$;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  begin update villages set validation = 'VALIDEE', commentaire_chef = null where nom = 'Village DEMO 2'; raise exception 'KO sans commentaire'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  update villages set validation = 'VALIDEE', commentaire_chef = 'vu sur place' where nom = 'Village DEMO 2';
  assert (select validation = 'VALIDEE' and valide_par = 'Chef Test' from villages where nom = 'Village DEMO 2'), 'chef valide un village';
  assert exists (select 1 from journal_decisions where num_demande = 'Village Village DEMO 2' and apres = 'VALIDEE'), 'journal village';
  begin perform enregistrer_village('R','D','Sous-préfecture DEMO','Village DEMO 2', '{"type":"Polygon","coordinates":[[[-5.4,6.8],[-5.4,6.9],[-5.3,6.9],[-5.4,6.8]]]}'); raise exception 'KO fichier par-dessus'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
end $$;
set local role postgres; set local request.jwt.claim.sub = '';

-- 6. Villages et équipe
set local role authenticated; set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  begin perform enregistrer_village('R','D','S','V'); raise exception 'KO village'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  update profils set role = 'chef'; assert not found, 'un agent se nomme chef';
end $$;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ declare carre text := '[[[-5.4,6.8],[-5.4,6.9],[-5.3,6.9],[-5.3,6.8],[-5.4,6.8]]]'; begin
  perform enregistrer_village('R','D','S','V');
  assert (select geom is null from villages where nom = 'V') and (select controle from controle_villages where nom = 'V') = 'A_LEVER', 'village sans limite';
  begin update villages set validation = 'VALIDEE', commentaire_chef = 'x' where nom = 'V'; raise exception 'KO valide sans limite'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  perform enregistrer_village('R','D','S','V', ('{"type":"FeatureCollection","features":[{"type":"Feature","properties":{},"geometry":{"type":"Polygon","coordinates":' || carre || '}}]}')::json);
  assert (select count(*) = 1 and bool_and(geom is not null) from villages where nom = 'V'), 'limite ajoutée';
  assert (select limite_source = 'FICHIER' and motifs::text like '%depuis un fichier%' and motifs::text like '%Empiète%' from controle_villages where nom = 'V'), 'limite par fichier';
  perform enregistrer_village('R2','D','S','V');
  assert (select geom is not null and region = 'R2' from villages where nom = 'V'), 'limite perdue';
  begin perform enregistrer_village('R','D','S','X', '{"type":"Polygon","coordinates":[[[246000,763000],[246000,764000],[247000,764000],[246000,763000]]]}'); raise exception 'KO mètres'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin perform enregistrer_village('R','D','S','X', '{"type":"Point","coordinates":[-5,7]}'); raise exception 'KO point'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin update profils set role = 'agent' where user_id = auth.uid(); raise exception 'KO dernier chef'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  update profils set nom = 'Agent Un', agent = 'agent1' where email = 'inconnu@test'; assert found, 'le chef gère son équipe';
  begin delete from profils; raise exception 'KO'; exception when insufficient_privilege then null; end;
end $$;

-- 7. Conflits et préparation par satellite
set local role postgres; set local request.jwt.claim.sub = '';
insert into localites values ('t1','Gonaté-Kro','village','D','R', st_centroid((select geom from villages where nom = 'Village DEMO 2'))), ('t2','Gonaté campement','hamlet','D','R', st_setsrid(st_makepoint(-5.3, 6.9), 4326));
do $$ begin
  assert pg_temp.v('Village DEMO 2', 'Autre village à l''intérieur de la limite : Gonaté-Kro'), 'village à l''intérieur';
  assert (select bool_and(bloquant = (texte like '%forêt%')) from motifs_parcelle(pg_temp.u('DEMO-0010')) where famille = 'Conflits'), 'forêt officielle : bloquant';
  assert not exists (select 1 from motifs_parcelle(pg_temp.u('DEMO-0003')) where famille = 'Conflits' and bloquant), 'carte ouverte : jamais bloquant';
  update zones_sensibles set officielle = false where type = 'FORET';
  assert not exists (select 1 from motifs_parcelle(pg_temp.u('DEMO-0010')) where famille = 'Conflits' and bloquant), 'forêt de carte ouverte : non bloquant';
  update zones_sensibles set officielle = true where type = 'FORET';
end $$;
set local role authenticated; set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  assert (select count(*) from chercher_localite('GONATE kro')) = 1 and (select nom from chercher_localite('gonate') limit 1) = 'Gonaté-Kro' and (select count(*) from chercher_localite('%')) = 0, 'recherche';
  begin perform demander_preparation((select uid from villages where nom = 'Village DEMO'), -5.3, 6.9); raise exception 'KO demande'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin perform enregistrer_zones('FORET', 'x', '{"type":"FeatureCollection","features":[]}'); raise exception 'KO couche'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin delete from zones_sensibles; raise exception 'KO zones'; exception when insufficient_privilege then null; end;
  begin update preparations set etat = 'PRETE'; raise exception 'KO préparation'; exception when insufficient_privilege then null; end;
  begin perform conflits(null, null); raise exception 'KO conflits'; exception when insufficient_privilege then null; end;
end $$;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000004';
do $$ begin assert (select count(*) from zones_carte) + (select count(*) from preparations_carte) + (select count(*) from localites) + (select count(*) from points_visite) = 0, 'compte désactivé : cartes'; end $$;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ declare u uuid := (select uid from villages where nom = 'Village DEMO'); begin
  perform demander_preparation(u, -5.3, 6.9); perform demander_preparation(u, -5.31, 6.9);
  assert (select etat = 'DEMANDEE' and lon = -5.31 from preparations_carte where village_uid = u), 'demande';
  begin perform demander_preparation(u, 2.3, 48.8); raise exception 'KO hors pays'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin perform enregistrer_zones('EAU', 'x', '{"type":"FeatureCollection","features":[]}'); raise exception 'KO type'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin perform enregistrer_zones('MINE', 'x', '{"type":"FeatureCollection","features":[{"type":"Feature","properties":null,"geometry":null}]}'); raise exception 'KO vide'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  begin perform enregistrer_zones('MINE', 'x', '{"type":"FeatureCollection","features":[{"type":"Feature","properties":{},"geometry":{"type":"Polygon","coordinates":[[[2,48],[2,49],[3,49],[2,48]]]}}]}'); raise exception 'KO France'; exception when raise_exception then if sqlerrm like 'KO%' then raise; end if; end;
  assert enregistrer_zones('MINE', 'Cadastre minier', '{"type":"FeatureCollection","features":[{"type":"Feature","properties":{"Code":"PE 1","NOM":"Permis Test"},"geometry":{"type":"Polygon","coordinates":[[[-5.4,6.8],[-5.4,7],[-5.2,7],[-5.2,6.8],[-5.4,6.8]]]}}]}') = 1, 'couche';
  assert enregistrer_zones('MINE', 'Cadastre minier', '{"type":"FeatureCollection","features":[{"type":"Feature","properties":{"Code":"PE 1","NOM":"Permis Test"},"geometry":{"type":"Polygon","coordinates":[[[-5.4,6.8],[-5.4,7],[-5.2,7],[-5.2,6.8],[-5.4,6.8]]]}}]}') = 1, 'couche rechargée';
  assert (select count(*) from zones_carte where type = 'MINE') = 1 and (select count(*) from zones_carte where type = 'FORET') = 1, 'remplacement';
  assert (select count(*) from zones_autour(u)) = 4 and (select count(*) from zones_autour((select uid from villages where nom = 'Village DEMO 3')) where not officielle) = 0, 'zones autour';
  assert pg_temp.a('DEMO-0001', 'dans le permis minier Permis Test') and not exists (select 1 from motifs_parcelle(pg_temp.u('DEMO-0001')) where famille = 'Conflits' and bloquant), 'permis minier : à vérifier seulement';
end $$;
set local role qfield_cadastre;
do $$ begin
  assert (select count(*) from preparations) > 0 and (select count(*) from zones_sensibles) > 0, 'QField lit les cartes';
  begin delete from zones_sensibles; raise exception 'KO QField zones'; exception when insufficient_privilege then null; end;
  begin update preparations set etat = 'PRETE'; raise exception 'KO QField préparation'; exception when insufficient_privilege then null; end;
end $$;
set local role anon;
do $$ begin
  begin perform 1 from foncier.zones_carte; raise exception 'KO anon zones'; exception when insufficient_privilege then null; end;
  begin perform foncier.chercher_localite('a'); raise exception 'KO anon recherche'; exception when insufficient_privilege then null; end;
end $$;
rollback;
\echo TOUS LES TESTS SONT OK
