-- Données FICTIVES : village, personnes et parcelles inventés. À ne pas mélanger avec de vraies données.
-- Coordonnées en mètres autour d'un point d'origine, puis converties en longitude / latitude.
begin;
set local search_path = foncier, extensions;
delete from parcelles where num_demande like 'DEMO-%';
delete from villages where nom like 'Village DEMO%';
delete from zones_sensibles where source = 'couche DEMO';

create function pg_temp.pt(x double precision, y double precision) returns geometry language sql as
$$ select st_transform(st_setsrid(st_makepoint(246000 + x, 763000 + y), 32630), 4326) $$;

-- Étape 1 : deux villages voisins, bornés sur le terrain. Le premier est bon et validé, le second a des erreurs voulues.
insert into villages (region, departement, sous_prefecture, nom) values
 ('Région DEMO', 'Département DEMO', 'Sous-préfecture DEMO', 'Village DEMO'),
 ('Région DEMO', 'Département DEMO', 'Sous-préfecture DEMO', 'Village DEMO 2');
insert into sommets_village (village_uid, num, type_sommet, precision_cm, photo, point_rattachement, agent, leve_le, gps_lon, gps_lat, geom)
select v.uid, i, 'BL', 20 + (i * 13) % 40, case when nom = 'Village DEMO 2' and i = 6 then null else 'demo_village_' || i || '.jpg' end, 'Station DEMO', 'Agent ' || q.agent,
       timestamptz '2026-12-07 08:00+00' + (i * 20 + q.agent * 1440) * interval '1 minute',
       st_x(pg_temp.pt(x + 1, y - 1)), st_y(pg_temp.pt(x + 1, y - 1)), pg_temp.pt(x, y)
  from villages v join (values
   ('Village DEMO',1,1,60,120),('Village DEMO',1,2,40,510),('Village DEMO',1,3,20,900),('Village DEMO',1,4,55,1360),('Village DEMO',1,5,90,1820),
   ('Village DEMO',1,6,455,1860),('Village DEMO',1,7,820,1900),('Village DEMO',1,8,1230,1880),('Village DEMO',1,9,1640,1860),('Village DEMO',1,10,1680,1455),
   ('Village DEMO',1,11,1720,1050),('Village DEMO',1,12,1700,610),('Village DEMO',1,13,1680,170),('Village DEMO',1,14,1290,130),('Village DEMO',1,15,900,90),('Village DEMO',1,16,480,105),
   ('Village DEMO 2',2,1,1680,170),('Village DEMO 2',2,2,1700,610),('Village DEMO 2',2,3,1720,1050),('Village DEMO 2',2,4,1680,1455),('Village DEMO 2',2,5,1640,1860),
   ('Village DEMO 2',2,6,2080,1900),('Village DEMO 2',2,7,2480,1830),('Village DEMO 2',2,8,2530,1120),('Village DEMO 2',2,9,2510,650),('Village DEMO 2',2,10,2450,200),('Village DEMO 2',2,11,2060,150)
  ) q(village, agent, i, x, y) on q.village = v.nom;
insert into troncons_village (village_uid, sommet_debut, sommet_fin, nature, nom, accord, pv_signe, date_pv)
select v.uid, d, f, nature, voisin, accord, pv, '2026-12-10' from villages v join (values
   ('Village DEMO',1,5,'VILLAGE','Village Ouest DEMO','ACCORD',true),('Village DEMO',5,9,'FORET','Forêt DEMO','ACCORD',true),
   ('Village DEMO',9,13,'VILLAGE','Village DEMO 2','ACCORD',true),('Village DEMO',13,1,'COURSDEAU','Rivière DEMO','ACCORD',true),
   ('Village DEMO 2',1,5,'VILLAGE','Village DEMO','ACCORD',true),('Village DEMO 2',5,7,'VILLAGE','Village Nord DEMO','DESACCORD',false),
   ('Village DEMO 2',7,10,'VILLAGE','Village Est DEMO','ACCORD',true),('Village DEMO 2',10,1,'COURSDEAU','Rivière DEMO','ACCORD',true)
  ) q(village, d, f, nature, voisin, accord, pv) on q.village = v.nom;
update villages set validation = 'VALIDEE', valide_par = 'Chef DEMO', valide_le = '2026-12-11 10:00+00' where nom = 'Village DEMO';

-- Points communs du parcellaire : les parcelles voisines utilisent exactement les mêmes
create temp table noeud (n text primary key, x double precision, y double precision) on commit drop;
insert into noeud values
 ('A',200,300),('B',620,260),('C',1050,330),('D',1500,280),('E',180,760),('F',600,800),('G',1080,740),('H',1520,790),
 ('I',230,1240),('J',640,1200),('K',1060,1260),('L',1490,1230),('M',210,1690),('N',650,1650),('O',1030,1700),('P',1510,1680),
 ('AB',400,265),('BC',840,310),('CD',1280,290),('EF',390,800),('FG',850,755),('GH',1290,780),
 ('IJ',430,1205),('JK',860,1245),('KL',1270,1228),('MN',420,1685),('NO',850,1662),('OP',1260,1705),
 ('AE',170,520),('BF',630,540),('CG',1040,530),('DH',1535,540),('EI',220,1010),('FJ',605,1000),('GK',1095,1000),('HL',1490,1010),
 ('IM',195,1460),('JN',665,1430),('KO',1030,1480),('LP',1525,1450),
 -- points faux, pour montrer les erreurs
 ('GK2',1131,1001),('JK2',860,1251),
 ('Q1',1560,1660),('Q2',1840,1640),('Q3',1850,1450),('Q4',1835,1260),('Q5',1560,1240),('Q6',1580,1450);

create function pg_temp.parcelle(num text, demandeur text, agent text, noeuds text[], non_bornes int[], jour timestamptz,
  minutes double precision, decalage double precision) returns uuid language plpgsql as $$
declare u uuid; i int; k noeud; g geometry; a geometry;
begin
  insert into parcelles (num_demande, village_uid, demandeur, num_piece, type_cf, mode_acces, date_constat, projet, ota, point_rattachement, agent)
  select num, uid, demandeur, 'DEMO-' || right(num, 4), 'INDIVIDUEL', 'HERITAGE', jour::date, 'Projet DEMO', 'Cabinet DEMO', 'Station DEMO', agent
    from villages where nom = 'Village DEMO' returning uid into u;
  for i in 1..array_length(noeuds, 1) loop
    select * into k from noeud where n = noeuds[i];
    g := pg_temp.pt(k.x, k.y); a := pg_temp.pt(k.x + 1.5 + decalage, k.y - 1);
    insert into sommets (parcelle_uid, num, type_sommet, precision_cm, photo, leve_le, gps_lon, gps_lat, geom)
    values (u, i, case when i = any(non_bornes) then 'NB' else 'BL' end,
            case when i = any(non_bornes) then 90 + (i * 17) % 70 else 18 + (i * 13) % 40 end,
            case when i = any(non_bornes) then null else 'demo_' || right(num, 4) || '_S' || i || '.jpg' end,
            jour + (i - 1) * minutes * interval '1 minute', st_x(a), st_y(a), g);
  end loop;
  return u;
end $$;
create function pg_temp.voisin(u uuid, d int, f int, nat text, nom text, pos text, sig text default 'SIGNEE') returns void language sql as
$$ insert into voisins (parcelle_uid, sommet_debut, sommet_fin, nature, nom, position, signature) values (u, d, f, nat, nom, pos, sig) $$;

do $$
declare u uuid; nb int[] := array[2,4,6,8];
begin
  -- 1 à 3 : rangée du sud
  u := pg_temp.parcelle('DEMO-0001', 'Awa DEMO', 'Agent 1', '{E,EF,F,BF,B,AB,A,AE}', nb, '2026-12-14 08:10+00', 9, 0);
  perform pg_temp.voisin(u,1,3,'PARCELLE','Yao DEMO','NORD'), pg_temp.voisin(u,3,5,'PARCELLE','Koffi DEMO','EST'),
          pg_temp.voisin(u,5,7,'COURS_EAU','Rivière DEMO','SUD','ABSENTE'), pg_temp.voisin(u,7,1,'PARCELLE','Bakary DEMO','OUEST');
  u := pg_temp.parcelle('DEMO-0002', 'Koffi DEMO', 'Agent 1', '{F,FG,G,CG,C,BC,B,BF}', nb, '2026-12-14 14:05+00', 8, 0);
  perform pg_temp.voisin(u,1,3,'PARCELLE','Adjoua DEMO','NORD'), pg_temp.voisin(u,3,5,'PARCELLE','Salif DEMO','EST'),
          pg_temp.voisin(u,5,7,'COURS_EAU','Rivière DEMO','SUD','ABSENTE'), pg_temp.voisin(u,7,1,'PARCELLE','Awa DEMO','OUEST','CARENCE');
  -- Bornes manquantes et précision trop faible
  u := pg_temp.parcelle('DEMO-0003', 'Salif DEMO', 'Agent 2', '{G,GH,H,DH,D,CD,C,CG}', '{2,4,5,6,8}', '2026-12-15 09:00+00', 8, 0);
  perform pg_temp.voisin(u,1,3,'PARCELLE','Mariam DEMO','NORD'), pg_temp.voisin(u,3,5,'PARCELLE','Issa DEMO','EST'),
          pg_temp.voisin(u,5,7,'COURS_EAU','Rivière DEMO','SUD','ABSENTE'), pg_temp.voisin(u,7,1,'PARCELLE','Koffi DEMO','OUEST');
  update sommets set precision_cm = 310 where parcelle_uid = u and num = 4;
  -- 4 à 6 : rangée du milieu. 5 et 6 se chevauchent
  u := pg_temp.parcelle('DEMO-0004', 'Yao DEMO', 'Agent 1', '{I,IJ,J,FJ,F,EF,E,EI}', nb, '2026-12-16 08:20+00', 10, 0);
  perform pg_temp.voisin(u,1,3,'PARCELLE','Fanta DEMO','NORD'), pg_temp.voisin(u,3,5,'PARCELLE','Adjoua DEMO','EST'),
          pg_temp.voisin(u,5,7,'PARCELLE','Awa DEMO','SUD'), pg_temp.voisin(u,7,1,'ROUTE','Route DEMO','OUEST','ABSENTE');
  update sommets set photo = null where parcelle_uid = u and num = 3;   -- photo oubliée
  u := pg_temp.parcelle('DEMO-0005', 'Adjoua DEMO', 'Agent 2', '{J,JK,K,GK2,G,FG,F,FJ}', nb, '2026-12-16 09:15+00', 9, 0);
  perform pg_temp.voisin(u,1,3,'PARCELLE','Kouamé DEMO','NORD'), pg_temp.voisin(u,3,5,'PARCELLE','Mariam DEMO','EST'),
          pg_temp.voisin(u,5,7,'PARCELLE','Koffi DEMO','SUD'), pg_temp.voisin(u,7,1,'PARCELLE','Yao DEMO','OUEST');
  u := pg_temp.parcelle('DEMO-0006', 'Mariam DEMO', 'Agent 3', '{K,KL,L,HL,H,GH,G,GK}', nb, '2026-12-17 08:40+00', 9, 0);
  perform pg_temp.voisin(u,1,3,'PARCELLE','Seydou DEMO','NORD'), pg_temp.voisin(u,3,5,'PARCELLE','Issa DEMO','EST'),
          pg_temp.voisin(u,5,7,'PARCELLE','Salif DEMO','SUD'), pg_temp.voisin(u,7,1,'PARCELLE','Adjoua DEMO','OUEST');
  -- 7 : un voisin n'a pas signé
  u := pg_temp.parcelle('DEMO-0007', 'Fanta DEMO', 'Agent 1', '{M,MN,N,JN,J,IJ,I,IM}', nb, '2026-12-17 13:30+00', 9, 0);
  perform pg_temp.voisin(u,1,3,'FORET','Forêt classée DEMO','NORD','ABSENTE'), pg_temp.voisin(u,3,5,'PARCELLE','Kouamé DEMO','EST','ABSENTE'),
          pg_temp.voisin(u,5,7,'PARCELLE','Yao DEMO','SUD'), pg_temp.voisin(u,7,1,'ROUTE','Route DEMO','OUEST','ABSENTE');
  -- 8 : petit vide avec la parcelle 5
  u := pg_temp.parcelle('DEMO-0008', 'Kouamé DEMO', 'Agent 2', '{N,NO,O,KO,K,JK2,J,JN}', nb, '2026-12-18 08:00+00', 8, 0);
  perform pg_temp.voisin(u,1,3,'FORET','Forêt classée DEMO','NORD','ABSENTE'), pg_temp.voisin(u,3,5,'PARCELLE','Seydou DEMO','EST'),
          pg_temp.voisin(u,5,7,'PARCELLE','Adjoua DEMO','SUD'), pg_temp.voisin(u,7,1,'PARCELLE','Fanta DEMO','OUEST');
  -- 9 : achat récent sans certificat, pièce d'identité oubliée
  u := pg_temp.parcelle('DEMO-0009', 'Seydou DEMO', 'Agent 3', '{O,OP,P,LP,L,KL,K,KO}', nb, '2026-12-18 09:30+00', 9, 0);
  perform pg_temp.voisin(u,1,3,'FORET','Forêt classée DEMO','NORD','ABSENTE'), pg_temp.voisin(u,3,5,'PARCELLE','Issa DEMO','EST'),
          pg_temp.voisin(u,5,7,'PARCELLE','Mariam DEMO','SUD'), pg_temp.voisin(u,7,1,'PARCELLE','Kouamé DEMO','OUEST');
  update parcelles set mode_acces = 'ACHAT', date_cession = '2021-03-08', num_piece = null where uid = u;
  -- 10 : hors du village, piste comme limite, agent resté loin et levé trop rapide
  u := pg_temp.parcelle('DEMO-0010', 'Issa DEMO', 'Agent 3', '{Q1,Q2,Q3,Q4,Q5,Q6}', '{3,6}', '2026-12-19 10:00+00', 1, 140);
  perform pg_temp.voisin(u,1,2,'PARCELLE','Drissa DEMO','NORD'), pg_temp.voisin(u,2,4,'PISTE','Piste DEMO','EST','ABSENTE'),
          pg_temp.voisin(u,4,5,'PARCELLE','Moussa DEMO','SUD'), pg_temp.voisin(u,5,1,'PARCELLE','Seydou DEMO','OUEST');
end $$;

-- Cartes de conflits et préparation par satellite, inventées elles aussi
insert into zones_sensibles (village_uid, type, nom, officielle, source, geom)
select v.uid, q.type, q.nom, false, 'données DEMO', st_transform(st_setsrid(st_translate(st_geomfromtext(q.wkt), 246000, 763000), 32630), 4326) from villages v cross join (values
  ('EAU', 'Rivière DEMO', 'MULTILINESTRING((-600 80,480 95,900 85,1200 180,1290 268,1400 200,1700 160,2500 190))'),
  ('ROUTE', 'Route DEMO', 'MULTILINESTRING((60 -400,100 300,150 520,163 760,203 1010,213 1240,188 1460,193 1690,180 1900))')) q(type, nom, wkt)
 where v.nom = 'Village DEMO';
insert into zones_sensibles (type, nom, officielle, source, geom) values ('FORET', 'DEMO', true, 'couche DEMO',
  st_multi(st_transform(st_setsrid(st_translate(st_geomfromtext('POLYGON((1760 1400,1760 1800,2200 1750,2150 1380,1760 1400))'), 246000, 763000), 32630), 4326)));
insert into villages (region, departement, sous_prefecture, nom) values ('Région DEMO', 'Département DEMO', 'Sous-préfecture DEMO', 'Village DEMO 3');
insert into preparations (village_uid, position, etat, demande_le, calcule_le, geom, resume)
select uid, pg_temp.pt(900, -900), 'PRETE', '2026-12-20 08:00+00', '2026-12-20 08:20+00',
  st_multi(st_transform(st_setsrid(st_translate(st_geomfromtext('POLYGON((60 90,480 95,900 85,1200 180,1290 268,1400 200,1700 160,1980 -300,1890 -900,2010 -1500,1500 -1960,900 -1850,300 -2010,-200 -1500,-90 -800,60 -300,60 90))'), 246000, 763000), 32630), 4326)),
  '{"voisins":[{"nom":"Village DEMO","longueur_m":1900},{"nom":"Village Est DEMO","longueur_m":1800},{"nom":"Village Sud DEMO","longueur_m":2700},{"nom":"Village Ouest DEMO","longueur_m":1700}],"occupation":{"Cultures":46,"Arbres":38,"Herbe":13,"Bâti":3},"part_eau":23}'
  from villages where nom = 'Village DEMO 3';
insert into points_visite (village_uid, num, libelle, geom) select uid, n, l, pg_temp.pt(x, y) from villages cross join (values
  (1,'Rencontre avec Village DEMO et Village Ouest DEMO',60,90),(2,'Limite avec Village DEMO',900,85),(3,'Rencontre avec Village DEMO et Village Est DEMO',1700,160),
  (4,'Rencontre avec Village Est DEMO et Village Sud DEMO',2010,-1500),(5,'Rencontre avec Village Sud DEMO et Village Ouest DEMO',-200,-1500)) q(n,l,x,y) where nom = 'Village DEMO 3';

update parcelles set superficie_declaree_ha = round((st_area(geom::geography) / 10000)::numeric, 1)
 where superficie_declaree_ha is null and num_demande like 'DEMO-%';
update parcelles set recu_le = (select max(leve_le) + interval '2 hours' from sommets s where s.parcelle_uid = parcelles.uid) where num_demande like 'DEMO-%';
update parcelles set validation = 'VALIDEE', valide_par = 'Chef DEMO', valide_le = '2026-12-15 17:20+00' where num_demande = 'DEMO-0001';
commit;
