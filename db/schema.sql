-- =====================================================================
-- Contrôle des collectes du foncier rural : base Supabase / PostGIS
-- Peut être relancé sans risque. Appliqué par GitHub Actions (« Installer la base »).
-- Tout est dans le schéma « foncier » : à exposer dans Supabase (Data API > Exposed schemas).
--
-- Sources des règles :
--  [ARR]  Arrêté interministériel n°0779 du 30 octobre 2025 (mesures d'une parcelle)
--  [CAT]  AFOR, MOI 3.1, annexe 4 : catalogue des motifs de rejet (mars 2025)
--  [SCC]  AFOR, MOI 3.1 : contrôles C01 à C51 de SCCARTO
--  [NOR]  AFOR, MOI 3.1, annexe 3 : normes techniques de délimitation (mars 2025)
--  [DTV]  Décret n°2019-263 du 27 mars 2019 (délimitation des territoires des villages)
--  [CHEF] Règle ajoutée pour contrôler les agents. Ce n'est PAS une règle AFOR.
-- =====================================================================
create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
-- Espace à part : le foncier peut partager le projet Supabase d'une autre appli sans toucher à ses tables.
create schema if not exists foncier;
grant usage on schema foncier, extensions to authenticated;
set search_path = foncier, extensions;

-- ---------- Listes prédéfinies ----------
create table if not exists foncier.ref_limites (
  code text primary key,
  libelle text not null,
  type_voisin text not null check (type_voisin in ('PERSONNE_PHYSIQUE','PERSONNE_MORALE','LIMITE_NATURELLE')),
  acceptee boolean not null,            -- false = motif de rejet dans le catalogue AFOR
  signature_requise boolean not null
);
insert into foncier.ref_limites values
  ('PARCELLE',          'Parcelle voisine',                      'PERSONNE_PHYSIQUE', true,  true),
  ('PERSONNE_MORALE',   'Terrain d''une entité ou d''un groupe', 'PERSONNE_MORALE',   true,  true),
  ('COURS_EAU',         'Cours d''eau permanent (avec emprise)', 'LIMITE_NATURELLE',  true,  false),
  ('ROUTE',             'Route (avec emprise)',                  'LIMITE_NATURELLE',  true,  false),
  ('FORET',             'Forêt classée, parc ou réserve',        'LIMITE_NATURELLE',  true,  false),
  ('BANDE_HT',          'Bande de ligne haute ou moyenne tension','LIMITE_NATURELLE', true,  false),
  ('PISTE',             'Piste',                                 'LIMITE_NATURELLE',  false, false),
  ('VOIE_FERREE',       'Voie ferrée',                           'LIMITE_NATURELLE',  false, false),
  ('LIGNE_ELECTRIQUE',  'Ligne électrique (sans la bande)',      'LIMITE_NATURELLE',  false, false),
  ('RUISSEAU',          'Ruisseau non permanent',                'LIMITE_NATURELLE',  false, false),
  ('VILLAGE',           'Village',                               'LIMITE_NATURELLE',  false, false),
  ('TERRE_COMMUNAUTAIRE','Terre communautaire sans nom',         'LIMITE_NATURELLE',  false, false),
  ('BAS_FOND',          'Bas-fond',                              'LIMITE_NATURELLE',  false, false),
  ('PLANTATION',        'Plantation',                            'LIMITE_NATURELLE',  false, false)
on conflict (code) do nothing;

-- ---------- Réglages (modifiables par le chef) ----------
create table if not exists foncier.regles_controle (
  id int primary key default 1 check (id = 1),
  bornes_min int not null default 4,                      -- [ARR] art. 4
  part_bornes_min double precision not null default 0.10, -- [ARR] art. 4
  precision_borne_cm double precision not null default 99,   -- [ARR] art. 4
  precision_sommet_cm double precision not null default 200, -- [ARR] art. 4
  distance_agent_max_m double precision not null default 20, -- [CHEF]
  vitesse_max_kmh double precision not null default 8,       -- [CHEF]
  ecart_superficie_pct double precision not null default 5,  -- [CHEF]
  distance_mitoyen_m double precision not null default 10    -- [CHEF] en dessous, deux parcelles sont dites mitoyennes
);
alter table foncier.regles_controle add column if not exists distance_bornes_village_m double precision not null default 500; -- [NOR] B.1
alter table foncier.regles_controle add column if not exists precision_village_cm double precision not null default 100;     -- [DTV] art. 16 : précision métrique
alter table foncier.regles_controle add column if not exists recul_route_m double precision not null default 12.5; -- [NOR] B.2, de chaque côté de l'axe
alter table foncier.regles_controle add column if not exists recul_eau_m double precision not null default 25;     -- [NOR] B.2, eaux navigables, lagunes, lacs, étangs
alter table foncier.regles_controle add column if not exists recul_mer_m double precision not null default 100;    -- [NOR] B.2
insert into foncier.regles_controle (id) values (1) on conflict do nothing;

-- ---------- Données de terrain ----------
create table if not exists foncier.villages (
  uid uuid primary key default gen_random_uuid(),
  region text not null, departement text not null, sous_prefecture text not null,
  nom text not null,
  geom geometry(MultiPolygon, 4326),          -- limite du territoire (DTV), vide tant qu'on ne l'a pas
  unique (sous_prefecture, nom)
);

create table if not exists foncier.parcelles (
  uid uuid primary key default gen_random_uuid(),   -- créé par le téléphone, donc utilisable hors ligne
  num_demande text not null,                         -- un doublon est signalé, pas refusé : hors ligne, l'agent ne peut pas savoir
  village_uid uuid not null references foncier.villages(uid),
  demandeur text not null,
  num_piece text,                                    -- numéro de la pièce d'identité
  type_cf text not null check (type_cf in ('INDIVIDUEL','COLLECTIF')),
  mode_acces text not null check (mode_acces in ('HERITAGE','ACHAT','DON','AUTRE')),
  date_cession date,
  cession_avec_cf boolean not null default false,    -- la parcelle cédée avait-elle déjà un CF ?
  superficie_declaree_ha double precision,
  litige boolean not null default false,
  litige_detail text,
  date_constat date,                                 -- PV de constat des limites
  projet text, ota text, point_rattachement text,
  agent text not null,
  remarques text,
  geom geometry(Polygon, 4326),                      -- calculé à partir des sommets, jamais dessiné à la main
  recu_le timestamptz not null default now(),
  validation text not null default 'A_CONTROLER' check (validation in ('A_CONTROLER','VALIDEE','REJETEE')),
  commentaire_chef text, valide_par text, valide_le timestamptz
);
create index if not exists parcelles_geom_idx on foncier.parcelles using gist (geom);
create index if not exists parcelles_agent_idx on foncier.parcelles (agent);

create table if not exists foncier.sommets (
  uid uuid primary key default gen_random_uuid(),
  parcelle_uid uuid not null references foncier.parcelles(uid) on delete cascade,
  num int not null check (num > 0),                  -- 1, 2, 3… dans le sens des aiguilles d'une montre
  type_sommet text not null check (type_sommet in ('BL','NB')),  -- BL = borné, NB = non borné
  type_leve text not null default 'GNSS' check (type_leve in ('GNSS','TERRESTRE','IMAGERIE')),
  precision_cm double precision,
  photo text,
  leve_le timestamptz,
  gps_lon double precision, gps_lat double precision, -- position du téléphone de l'agent
  geom geometry(Point, 4326) not null
);
create index if not exists sommets_parcelle_idx on foncier.sommets (parcelle_uid, num);

create table if not exists foncier.voisins (           -- un tronçon de limite = un voisin
  uid uuid primary key default gen_random_uuid(),
  parcelle_uid uuid not null references foncier.parcelles(uid) on delete cascade,
  sommet_debut int not null, sommet_fin int not null, -- dans le sens des aiguilles d'une montre
  nature text not null references foncier.ref_limites(code),
  nom text,                                           -- nom du voisin ou du cours d'eau
  position text check (position in ('NORD','SUD','EST','OUEST')),
  signature text not null default 'ABSENTE' check (signature in ('SIGNEE','CARENCE','ABSENTE'))
);
create index if not exists voisins_parcelle_idx on foncier.voisins (parcelle_uid);

-- ---------- Étape 1 : la limite du village, levée sur le terrain ----------
alter table foncier.villages add column if not exists limite_source text check (limite_source in ('LEVE','FICHIER'));  -- levée par les agents, ou chargée par le chef
alter table foncier.villages add column if not exists validation text not null default 'A_CONTROLER' check (validation in ('A_CONTROLER','VALIDEE','REJETEE'));
alter table foncier.villages add column if not exists commentaire_chef text;
alter table foncier.villages add column if not exists valide_par text;
alter table foncier.villages add column if not exists valide_le timestamptz;
update foncier.villages set limite_source = 'FICHIER' where geom is not null and limite_source is null;

create table if not exists foncier.sommets_village (   -- une borne à chaque changement de direction et à chaque intersection
  uid uuid primary key default gen_random_uuid(),
  village_uid uuid not null references foncier.villages(uid) on delete cascade,
  num int not null check (num > 0),                    -- dans le sens des aiguilles d'une montre
  type_sommet text not null check (type_sommet in ('BL','BT1','BT2')),  -- borne limite, une borne témoin, deux bornes témoins
  type_leve text not null default 'GNSS' check (type_leve in ('GNSS','TERRESTRE','IMAGERIE')),
  precision_cm double precision, photo text, point_rattachement text,
  agent text not null, leve_le timestamptz,
  gps_lon double precision, gps_lat double precision,
  geom geometry(Point, 4326) not null
);
create index if not exists sommets_village_idx on foncier.sommets_village (village_uid, num);

create table if not exists foncier.troncons_village (  -- un tronçon = la limite avec un seul voisin, et son PV de constat
  uid uuid primary key default gen_random_uuid(),
  village_uid uuid not null references foncier.villages(uid) on delete cascade,
  sommet_debut int not null, sommet_fin int not null,
  nature text not null check (nature in ('VILLAGE','DOMAINE_PUBLIC','COURSDEAU','FORET')),
  nom text,                                            -- nom du village voisin, du domaine ou du cours d'eau
  accord text not null default 'ABSENT' check (accord in ('ACCORD','DESACCORD','ABSENT')),
  pv_signe boolean not null default false, date_pv date, photo_pv text, remarques text
);
create index if not exists troncons_village_idx on foncier.troncons_village (village_uid);

-- ---------- La limite de la parcelle suit toujours les sommets ----------
-- Les contrôles SCCARTO C12, C13, C23 et C24 (points = sommets) sont donc respectés d'office.
create or replace function foncier.recalculer_parcelle(p uuid)
returns void language plpgsql security definer set search_path = foncier, extensions as $$
declare n int; g geometry;
begin
  select count(*), st_makeline(geom order by num, leve_le, uid) into n, g from sommets where parcelle_uid = p;
  if n >= 3 then g := st_makepolygon(st_addpoint(g, st_startpoint(g))); else g := null; end if;
  update parcelles set geom = g where uid = p and geom is distinct from g;
end $$;
revoke execute on function foncier.recalculer_parcelle(uuid) from public;

create or replace function foncier.detail_modifie()
returns trigger language plpgsql security definer set search_path = foncier, extensions as $$
declare p uuid;
begin
  if tg_op = 'UPDATE' and new is not distinct from old then return null; end if;
  for p in select distinct x from unnest(array[
      case when tg_op <> 'DELETE' then new.parcelle_uid end,
      case when tg_op <> 'INSERT' then old.parcelle_uid end]) x where x is not null loop
    if tg_table_name = 'sommets' then perform recalculer_parcelle(p); end if;
    -- Une donnée change après la décision : la parcelle redevient « à contrôler »
    update parcelles set validation = 'A_CONTROLER', valide_par = null, valide_le = null
     where uid = p and validation <> 'A_CONTROLER';
  end loop;
  return null;
end $$;
drop trigger if exists trg_sommets on foncier.sommets;
create trigger trg_sommets after insert or update or delete on foncier.sommets
  for each row execute function foncier.detail_modifie();
drop trigger if exists trg_voisins on foncier.voisins;
create trigger trg_voisins after insert or update or delete on foncier.voisins
  for each row execute function foncier.detail_modifie();

-- Même principe pour le village
create or replace function foncier.village_modifie()
returns trigger language plpgsql security definer set search_path = foncier, extensions as $$
declare v uuid; n int; g geometry;
begin
  if tg_op = 'UPDATE' and new is not distinct from old then return null; end if;
  for v in select distinct x from unnest(array[
      case when tg_op <> 'DELETE' then new.village_uid end,
      case when tg_op <> 'INSERT' then old.village_uid end]) x where x is not null loop
    if tg_table_name = 'sommets_village' then
      select count(*), st_makeline(geom order by num, leve_le, uid) into n, g from sommets_village where village_uid = v;
      if n >= 3 then
        update villages set geom = st_multi(st_makepolygon(st_addpoint(g, st_startpoint(g)))), limite_source = 'LEVE' where uid = v;
      else   -- une limite chargée depuis un fichier reste en place tant que le levé n'a pas 3 bornes
        update villages set geom = null, limite_source = null where uid = v and limite_source = 'LEVE';
      end if;
    end if;
    update villages set validation = 'A_CONTROLER', valide_par = null, valide_le = null where uid = v and validation <> 'A_CONTROLER';
  end loop;
  return null;
end $$;
drop trigger if exists trg_village on foncier.sommets_village;
create trigger trg_village after insert or update or delete on foncier.sommets_village
  for each row execute function foncier.village_modifie();
drop trigger if exists trg_village on foncier.troncons_village;
create trigger trg_village after insert or update or delete on foncier.troncons_village
  for each row execute function foncier.village_modifie();

-- ---------- Comptes ----------
create table if not exists foncier.profils (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text, nom text,
  role text not null default 'agent' check (role in ('chef','agent')),
  actif boolean not null default true,
  agent text                                          -- nom de l'agent tel qu'il apparaît dans QField
);
create or replace function foncier.creer_profil()
returns trigger language plpgsql security definer set search_path = foncier as $$
begin
  insert into profils (user_id, email) values (new.id, new.email) on conflict do nothing;
  return new;
end $$;
drop trigger if exists trg_creer_profil_foncier on auth.users;
create trigger trg_creer_profil_foncier after insert on auth.users for each row execute function foncier.creer_profil();
insert into foncier.profils (user_id, email) select id, email from auth.users on conflict do nothing;
-- Installation : s'il n'y a encore aucun chef, le plus ancien compte le devient. Ensuite, le chef gère l'équipe dans l'appli.
update foncier.profils set role = 'chef'
 where user_id = (select id from auth.users order by created_at limit 1) and not exists (select 1 from foncier.profils where role = 'chef');
-- Il doit toujours rester un chef actif
create or replace function foncier.garder_un_chef()
returns trigger language plpgsql security definer set search_path = foncier as $$
begin
  if old.role = 'chef' and old.actif and not (new.role = 'chef' and new.actif)
     and not exists (select 1 from profils where role = 'chef' and actif and user_id <> old.user_id) then
    raise exception 'Il doit rester au moins un chef actif';
  end if;
  return new;
end $$;
drop trigger if exists trg_garder_un_chef on foncier.profils;
create trigger trg_garder_un_chef before update on foncier.profils for each row execute function foncier.garder_un_chef();

create or replace function foncier.est_chef() returns boolean
language sql stable security definer set search_path = foncier as
$$ select exists (select 1 from profils where user_id = auth.uid() and role = 'chef' and actif) $$;
create or replace function foncier.mon_agent() returns text
language sql stable security definer set search_path = foncier as
$$ select agent from profils where user_id = auth.uid() and actif $$;

-- ---------- Préparation par satellite et conflits de terre ----------
-- Remplies par le robot « Préparer les villages » (dossier prepa/) avec des données ouvertes, sauf les couches officielles chargées par le chef.
create table if not exists foncier.localites (          -- villages et hameaux d'OpenStreetMap
  id text primary key, nom text not null, type text not null, departement text, region text,
  geom geometry(Point, 4326) not null
);
create index if not exists localites_geom_idx on foncier.localites using gist (geom);

create table if not exists foncier.preparations (       -- limite PROPOSÉE : une hypothèse de travail, jamais la limite du village
  village_uid uuid primary key references foncier.villages(uid) on delete cascade,
  position geometry(Point, 4326) not null,
  etat text not null default 'DEMANDEE' check (etat in ('DEMANDEE','PRETE','ERREUR')),
  demande_le timestamptz not null default now(), calcule_le timestamptz,
  geom geometry(MultiPolygon, 4326),
  resume jsonb                                          -- voisins, occupation du sol, part de la limite le long de l'eau
);
create table if not exists foncier.points_visite (      -- où aller en premier pour vérifier l'hypothèse avec les villages
  uid uuid primary key default gen_random_uuid(),
  village_uid uuid not null references foncier.villages(uid) on delete cascade,
  num int not null, libelle text not null, geom geometry(Point, 4326) not null
);
create index if not exists points_visite_idx on foncier.points_visite (village_uid, num);

create table if not exists foncier.zones_sensibles (
  uid uuid primary key default gen_random_uuid(),
  village_uid uuid references foncier.villages(uid) on delete cascade,   -- vide pour une couche officielle : elle vaut partout
  type text not null check (type in ('EAU','MER','ROUTE','PROTEGE','FORET','MINE')),
  nom text, officielle boolean not null default false, source text not null,
  geom geometry(Geometry, 4326) not null
);
create index if not exists zones_geom_idx on foncier.zones_sensibles using gist (geom);
create index if not exists zones_village_idx on foncier.zones_sensibles (village_uid);

-- Ce qui touche une limite, avec le recul demandé par l'annexe 3 du MOI, et la surface concernée
create or replace function foncier.conflits(g geometry, types text[])
returns table (type text, nom text, officielle boolean, recul double precision, m2 double precision, source text)
language sql stable set search_path = foncier, extensions as $$
  with z as (
    select z.type, z.nom, z.officielle, d.recul, min(z.source) as source, st_collect(st_intersection(z.geom, st_expand(g, 0.002))) as geom
      from zones_sensibles z cross join regles_controle r
      cross join lateral (select case z.type when 'EAU' then r.recul_eau_m when 'MER' then r.recul_mer_m when 'ROUTE' then r.recul_route_m else 0 end) d(recul)
     where z.type = any(types) and z.geom && st_expand(g, 0.002)
     group by z.type, z.nom, z.officielle, d.recul)
  select z.type, z.nom, z.officielle, z.recul, a.m2, z.source from z cross join lateral (
    select st_area(st_intersection(g, case when z.recul > 0 then st_buffer(z.geom::geography, z.recul)::geometry
                                           else st_unaryunion(st_collectionextract(z.geom, 3)) end)::geography)) a(m2)
   where a.m2 > 1 order by z.officielle desc, a.m2 desc
$$;
revoke execute on function foncier.conflits(geometry, text[]) from public;

-- ---------- Les contrôles ----------
-- Une ligne par problème. bloquant = motif de rejet ou règle de l'AFOR ; sinon simple point à vérifier.
create or replace function foncier.motifs_parcelle(p_uid uuid)
returns table (famille text, bloquant boolean, texte text, source text)
language plpgsql stable security definer set search_path = foncier, extensions as $$
declare
  p parcelles; r regles_controle; v villages;
  n int; nb int; aire double precision; duree double precision; k int; t text; x record;
begin
  select * into p from parcelles where uid = p_uid;
  -- Même droit que la lecture : le chef, ou l'agent pour ses propres parcelles
  if p.uid is null or not (est_chef() or p.agent = mon_agent()
     or session_user in ('postgres','supabase_admin') and auth.uid() is null) then return; end if;
  select * into r from regles_controle where id = 1;
  select * into v from villages where uid = p.village_uid;
  select count(*), count(*) filter (where type_sommet = 'BL') into n, nb from sommets where parcelle_uid = p.uid;

  -- === Limites ===
  famille := 'Limites'; bloquant := true;
  if p.geom is null then
    texte := 'Limite incomplète : ' || n || ' sommet(s), il en faut au moins 3'; source := 'SCCARTO C22'; return next;
  elsif not st_isvalid(p.geom) then
    texte := 'La limite se croise elle-même'; source := 'SCCARTO C22'; return next;
  else
    aire := st_area(p.geom::geography);
    if st_ispolygonccw(p.geom) then
      texte := 'Sommets numérotés dans le mauvais sens (il faut le sens des aiguilles d''une montre)';
      source := 'MOI 3.1, annexe 3'; return next;
    end if;
    if v.geom is null then
      texte := 'Limite du village ' || v.nom || ' pas encore chargée : contrôle impossible'; source := 'SCCARTO C26';
      bloquant := false; return next; bloquant := true;
    elsif not st_coveredby(p.geom, v.geom) then
      texte := case when st_intersects(p.geom, v.geom)
        then replace(round((st_area(st_difference(p.geom, v.geom)::geography) / 10000)::numeric, 2)::text, '.', ',') || ' ha hors du territoire de ' || v.nom
        else 'Parcelle entièrement hors du territoire de ' || v.nom end;
      source := 'SCCARTO C26'; return next;
    end if;
    if v.geom is not null and v.validation <> 'VALIDEE' then
      texte := 'La limite du village ' || v.nom || ' n''est pas encore validée'; source := 'Contrôle interne';
      bloquant := false; return next; bloquant := true;
    end if;
    for x in
      select a.num_demande, st_area(st_intersection(p.geom, a.geom)::geography) as m2,
        (select count(*) from (
           select 1 from st_dumppoints(st_removepoint(st_exteriorring(p.geom), 0)) d
            where st_dwithin(d.geom::geography, a.geom::geography, r.distance_mitoyen_m)
              and not exists (select 1 from sommets s where s.parcelle_uid = a.uid and st_dwithin(s.geom, d.geom, 1e-8))
           union all
           select 1 from sommets s
            where s.parcelle_uid = a.uid and st_dwithin(s.geom::geography, p.geom::geography, r.distance_mitoyen_m)
              and not exists (select 1 from sommets o where o.parcelle_uid = p.uid and st_dwithin(s.geom, o.geom, 1e-8))
         ) q) as ecarts
        from parcelles a
       where a.uid <> p.uid and a.geom is not null and st_isvalid(a.geom)
         and a.geom && st_expand(p.geom, 0.001)
         and st_dwithin(a.geom::geography, p.geom::geography, r.distance_mitoyen_m)
       order by a.num_demande
    loop
      if x.m2 > 1 then
        texte := 'Chevauche la parcelle ' || x.num_demande || ' sur ' || round(x.m2::numeric) || ' m²';
        source := 'SCCARTO C29'; return next;
      elsif x.ecarts > 0 then
        texte := 'Limite mal raccordée avec la parcelle ' || x.num_demande || ' (' || x.ecarts || ' sommet(s) non partagé(s))';
        source := 'SCCARTO C14 et C25'; return next;
      end if;
    end loop;
  end if;
  -- === Conflits === : eau, routes, forêts, permis. Les cartes ouvertes sont approximatives : point à vérifier, jamais bloquant
  famille := 'Conflits';
  if p.geom is not null and st_isvalid(p.geom) then
    for x in select * from conflits(p.geom, array['EAU','MER','ROUTE','PROTEGE','FORET','MINE']) loop
      t := case when x.m2 >= 100 then replace(round((x.m2 / 10000)::numeric, 2)::text, '.', ',') || ' ha' else round(x.m2::numeric) || ' m²' end;
      bloquant := x.officielle and x.type in ('FORET','PROTEGE');
      texte := case x.type
        when 'EAU' then t || ' à moins de ' || replace(x.recul::text, '.', ',') || ' m de l''eau' || coalesce(' (' || x.nom || ')', '')
        when 'MER' then t || ' à moins de ' || replace(x.recul::text, '.', ',') || ' m de la mer'
        when 'ROUTE' then t || ' à moins de ' || replace(x.recul::text, '.', ',') || ' m de l''axe d''une route' || coalesce(' (' || x.nom || ')', '')
        when 'FORET' then t || ' dans la forêt classée' || coalesce(' ' || x.nom, '')
        when 'PROTEGE' then t || ' dans l''aire protégée' || coalesce(' ' || x.nom, '')
        else t || ' dans le permis minier' || coalesce(' ' || x.nom, '') end;
      source := case when x.type in ('EAU','MER','ROUTE') then 'MOI 3.1, annexe 3, B.2' when x.type = 'MINE' then 'Contrôle interne' else 'Loi 98-750, art. 2' end
                || '. Carte : ' || x.source;
      return next;
    end loop;
  end if;
  famille := 'Limites'; bloquant := true;
  select string_agg(distinct 'S' || b.num, ', ') into t from sommets a join sommets b
    on a.parcelle_uid = b.parcelle_uid and a.num < b.num and st_dwithin(a.geom, b.geom, 1e-8) where a.parcelle_uid = p.uid;
  if t is not null then texte := 'Sommet en double : ' || t; source := 'SCCARTO C19'; return next; end if;
  select string_agg('S' || num, ', ' order by num) into t from
    (select num from sommets where parcelle_uid = p.uid group by num having count(*) > 1) d;
  if t is not null then texte := 'Numéro de sommet utilisé deux fois : ' || t; source := 'SCCARTO C19'; return next; end if;

  -- === Bornes ===
  famille := 'Bornes';
  k := greatest(r.bornes_min, ceil(n * r.part_bornes_min)::int);
  if nb < k then texte := nb || ' borne(s), il en faut au moins ' || k; source := 'Arrêté 0779, art. 4'; return next; end if;
  select string_agg('S' || s.num, ', ' order by s.num) into t from sommets s
   where s.parcelle_uid = p.uid and s.type_sommet = 'NB'
     and exists (select 1 from voisins w where w.parcelle_uid = p.uid and w.sommet_debut = s.num);
  if t is not null then texte := 'Pas de borne au changement de voisin : ' || t; source := 'Arrêté 0779, art. 5'; return next; end if;
  select string_agg('S' || num || ' (' || round(precision_cm::numeric) || ' cm)', ', ' order by num) into t from sommets
   where parcelle_uid = p.uid and precision_cm > case type_sommet when 'BL' then r.precision_borne_cm else r.precision_sommet_cm end;
  if t is not null then texte := 'Précision insuffisante : ' || t; source := 'Arrêté 0779, art. 4'; return next; end if;
  select string_agg('S' || num, ', ' order by num) into t from sommets where parcelle_uid = p.uid and precision_cm is null;
  if t is not null then texte := 'Précision non renseignée : ' || t; source := 'Arrêté 0779, art. 2'; return next; end if;

  -- === Voisins ===
  famille := 'Voisins';
  -- Les tronçons doivent faire le tour complet, sans trou ni répétition
  if n >= 3 and exists (
       select 1 from sommets s where s.parcelle_uid = p.uid and 1 <> (
         select count(*) from voisins w where w.parcelle_uid = p.uid
            and case when w.sommet_debut < w.sommet_fin then s.num >= w.sommet_debut and s.num < w.sommet_fin
                     else s.num >= w.sommet_debut or s.num < w.sommet_fin end)) then
    texte := 'Le tour de la parcelle n''est pas complet : une partie de la limite est sans voisin ou en a deux';
    source := 'MOI 3.1, table CF_Lignes'; return next;
  end if;
  for x in select w.*, l.libelle, l.acceptee, l.signature_requise from voisins w join ref_limites l on l.code = w.nature
            where w.parcelle_uid = p.uid order by w.sommet_debut loop
    t := 'S' || x.sommet_debut || ' à S' || x.sommet_fin;
    if not x.acceptee then
      texte := 'Limite refusée (' || t || ') : ' || lower(x.libelle); source := 'Catalogue AFOR, 4a'; return next;
    elsif nullif(trim(x.nom), '') is null and x.nature <> 'BANDE_HT' then
      texte := 'Nom manquant (' || t || ') : ' || lower(x.libelle); source := 'Catalogue AFOR, 4a'; return next;
    end if;
    if x.signature_requise and x.signature = 'ABSENTE' then
      texte := coalesce(x.nom, 'Voisin') || ' n''a pas signé, et il n''y a pas de formulaire de carence';
      source := 'Catalogue AFOR, 4a'; return next;
    end if;
  end loop;

  -- === Dossier ===
  famille := 'Dossier';
  if exists (select 1 from parcelles a where a.uid <> p.uid and lower(trim(a.num_demande)) = lower(trim(p.num_demande))) then
    texte := 'Numéro de demande déjà utilisé par une autre parcelle'; source := 'Catalogue AFOR, 1a'; return next;
  end if;
  if nullif(trim(p.num_piece), '') is null then texte := 'Numéro de la pièce d''identité manquant'; source := 'Catalogue AFOR, 2a'; return next; end if;
  if p.date_constat is null then texte := 'Date du PV de constat des limites manquante'; source := 'Catalogue AFOR, 4a'; return next; end if;
  if nullif(trim(p.ota), '') is null then texte := 'Opérateur technique agréé non renseigné'; source := 'Catalogue AFOR, 1a'; return next; end if;
  if nullif(trim(p.point_rattachement), '') is null then texte := 'Point de rattachement géodésique manquant'; source := 'Arrêté 0779, art. 2'; return next; end if;
  if p.mode_acces in ('ACHAT','DON') and p.date_cession is null then
    texte := 'Date de la cession manquante'; source := 'Catalogue AFOR, 3c'; return next;
  elsif p.mode_acces in ('ACHAT','DON') and p.date_cession > date '2019-10-14' and not p.cession_avec_cf then
    texte := 'Cession du ' || to_char(p.date_cession, 'DD/MM/YYYY') || ', après le 14/10/2019, sans certificat foncier';
    source := 'Catalogue AFOR, 3c'; return next;
  end if;
  if p.litige then texte := 'Litige signalé' || coalesce(' : ' || p.litige_detail, ''); source := 'Catalogue AFOR, 3d'; return next; end if;
  bloquant := false;
  if aire > 0 and p.superficie_declaree_ha is not null
     and abs(p.superficie_declaree_ha * 10000 - aire) / aire * 100 > r.ecart_superficie_pct then
    texte := 'Superficie déclarée ' || replace(p.superficie_declaree_ha::text, '.', ',') || ' ha, mesurée '
             || replace(round((aire / 10000)::numeric, 2)::text, '.', ',') || ' ha';
    source := 'Contrôle interne'; return next;
  end if;

  -- === Agent === (contrôles internes, pas des règles AFOR)
  famille := 'Agent'; source := 'Contrôle interne';
  select count(*), max(st_distance(geom::geography, st_setsrid(st_makepoint(gps_lon, gps_lat), 4326)::geography))
    into k, aire from sommets where parcelle_uid = p.uid and type_leve <> 'IMAGERIE' and gps_lon is not null
     and st_distance(geom::geography, st_setsrid(st_makepoint(gps_lon, gps_lat), 4326)::geography) > r.distance_agent_max_m;
  if k > 0 then texte := 'Agent loin de ' || k || ' sommet(s), jusqu''à ' || round(aire::numeric) || ' m'; return next; end if;
  select count(*) into k from sommets where parcelle_uid = p.uid and type_leve <> 'IMAGERIE' and (gps_lon is null or gps_lat is null);
  if k > 0 then texte := 'Position de l''agent absente sur ' || k || ' sommet(s)'; return next; end if;
  select string_agg('S' || num, ', ' order by num) into t from sommets where parcelle_uid = p.uid and type_sommet = 'BL' and nullif(photo, '') is null;
  if t is not null then texte := 'Borne sans photo : ' || t; return next; end if;
  -- Du premier au dernier sommet : trop rapide pour une marche = suspect
  select extract(epoch from max(leve_le) - min(leve_le)) into duree from sommets where parcelle_uid = p.uid and type_leve <> 'IMAGERIE';
  select st_length(st_makeline(geom order by num)::geography) into aire from sommets where parcelle_uid = p.uid and type_leve <> 'IMAGERIE';
  if duree is not null and aire > 100 and aire / 1000 > r.vitesse_max_kmh * greatest(duree, 1) / 3600 then
    texte := round((aire / 1000)::numeric, 1)::text || ' km levés en ' || ceil(duree / 60) || ' min : trop rapide à pied';
    texte := replace(texte, '.', ','); return next;
  end if;
end $$;
revoke execute on function foncier.motifs_parcelle(uuid) from public, anon;
grant execute on function foncier.motifs_parcelle(uuid) to authenticated;

-- Les contrôles de la limite d'un village
create or replace function foncier.motifs_village(p_uid uuid)
returns table (famille text, bloquant boolean, texte text, source text)
language plpgsql stable security definer set search_path = foncier, extensions as $$
declare v villages; r regles_controle; n int; k int; d double precision; duree double precision; t text; x record;
begin
  select * into v from villages where uid = p_uid;
  if v.uid is null or not (est_chef() or mon_agent() is not null
     or session_user in ('postgres','supabase_admin') and auth.uid() is null) then return; end if;
  select * into r from regles_controle where id = 1;
  select count(*) into n from sommets_village where village_uid = v.uid;
  if v.geom is null and n = 0 then return; end if;     -- rien n'a encore été levé

  -- === Limites ===
  famille := 'Limites'; bloquant := true;
  if v.geom is null then
    texte := 'Limite incomplète : ' || n || ' borne(s), il en faut au moins 3'; source := 'SCCARTO C22'; return next;
  elsif not st_isvalid(v.geom) then
    texte := 'La limite se croise elle-même'; source := 'SCCARTO C22'; return next;
  else
    if v.limite_source = 'LEVE' and st_ispolygonccw(v.geom) then
      texte := 'Bornes numérotées dans le mauvais sens (il faut le sens des aiguilles d''une montre)'; source := 'MOI 3.1, table DTV_Lignes'; return next;
    end if;
    -- Deux villages levés à 1 m près peuvent se recouvrir d'une bande très fine : on signale au-delà de cette largeur
    for x in select o.nom, st_area(i.g::geography) as m2, st_perimeter(i.g::geography) / 2 as longueur
               from villages o cross join lateral (select st_collectionextract(st_intersection(v.geom, o.geom), 3) as g) i
              where o.uid <> v.uid and o.geom is not null and st_isvalid(o.geom) and o.geom && v.geom and not st_isempty(i.g) order by o.nom loop
      if x.m2 / greatest(x.longueur, 1) > r.precision_village_cm / 100 then
        texte := 'Empiète sur le village ' || x.nom || ' : ' || replace(round((x.m2 / 10000)::numeric, 2)::text, '.', ',') || ' ha'; source := 'Contrôle interne'; return next;
      end if;
    end loop;
  end if;
  -- === Conflits === (à vérifier sur place, jamais bloquant pour un village)
  if v.geom is not null and st_isvalid(v.geom) then
    famille := 'Conflits'; bloquant := false;
    for x in select * from conflits(v.geom, array['PROTEGE','FORET','MINE']) loop
      texte := replace(round((x.m2 / 10000)::numeric, 2)::text, '.', ',') || ' ha '
        || case x.type when 'FORET' then 'dans la forêt classée' when 'PROTEGE' then 'dans l''aire protégée' else 'dans le permis minier' end || coalesce(' ' || x.nom, '');
      source := case when x.type = 'MINE' then 'Contrôle interne' else 'Loi 98-750, art. 2' end || '. Carte : ' || x.source; return next;
    end loop;
    select string_agg(q.nom, ', ' order by q.nom) into t from (
      select distinct l.nom from localites l where l.type = 'village' and st_contains(v.geom, l.geom) and lower(trim(l.nom)) <> lower(trim(v.nom))
        and not exists (select 1 from preparations a where a.village_uid = v.uid and st_dwithin(a.position::geography, l.geom::geography, 500)) limit 8) q;
    if t is not null then texte := 'Autre village à l''intérieur de la limite : ' || t; source := 'Contrôle interne. Carte : OpenStreetMap'; return next; end if;
    famille := 'Limites'; bloquant := true;
  end if;
  if v.limite_source = 'FICHIER' and n = 0 then
    bloquant := false; texte := 'Limite chargée depuis un fichier : bornes et voisins non contrôlés'; source := 'Contrôle interne'; return next;
    return;
  end if;
  select string_agg('B' || num, ', ' order by num) into t from (select num from sommets_village where village_uid = v.uid group by num having count(*) > 1) q;
  if t is not null then texte := 'Numéro de borne utilisé deux fois : ' || t; source := 'SCCARTO C19'; return next; end if;
  select string_agg(manque::text, ', ' order by manque) into t from (
    select manque from generate_series(1, (select max(num) from sommets_village where village_uid = v.uid)) manque
     where not exists (select 1 from sommets_village where village_uid = v.uid and num = manque) limit 10) q;
  if t is not null then bloquant := false; texte := 'Numéro de borne manquant : ' || t; source := 'Contrôle interne'; return next; bloquant := true; end if;

  -- === Bornes ===
  famille := 'Bornes';
  if n >= 3 then
    select string_agg('B' || num || ' à B' || suivant || ' (' || round(m::numeric) || ' m)', ', ' order by num) into t from (
      select a.num, coalesce(lead(a.num) over w, first_value(a.num) over w) as suivant,
             st_distance(a.geom::geography, coalesce(lead(a.geom) over w, first_value(a.geom) over w)::geography) as m
        from sommets_village a where a.village_uid = v.uid window w as (order by a.num, a.leve_le, a.uid rows between unbounded preceding and unbounded following)) q
     where m > r.distance_bornes_village_m;
    if t is not null then texte := 'Plus de ' || r.distance_bornes_village_m || ' m entre deux bornes : ' || t; source := 'MOI 3.1, annexe 3, B.1'; return next; end if;
  end if;
  select string_agg('B' || num || ' (' || round(precision_cm::numeric) || ' cm)', ', ' order by num) into t from sommets_village
   where village_uid = v.uid and precision_cm > r.precision_village_cm;
  if t is not null then texte := 'Précision insuffisante : ' || t; source := 'Décret 2019-263, art. 16'; return next; end if;
  select string_agg('B' || num, ', ' order by num) into t from sommets_village where village_uid = v.uid and precision_cm is null;
  if t is not null then texte := 'Précision non renseignée : ' || t; source := 'Décret 2019-263, art. 16'; return next; end if;
  select string_agg('B' || num, ', ' order by num) into t from sommets_village where village_uid = v.uid and nullif(trim(point_rattachement), '') is null;
  if t is not null then texte := 'Point de rattachement géodésique manquant : ' || t; source := 'Décret 2019-263, art. 16'; return next; end if;
  select string_agg('B' || num, ', ' order by num) into t from sommets_village where village_uid = v.uid and type_sommet <> 'BL';
  if t is not null then
    bloquant := false; texte := 'Borne témoin, la vraie limite passe à côté : ' || t; source := 'MOI 3.1, annexe 3, C.2'; return next; bloquant := true;
  end if;

  -- === Voisins ===
  famille := 'Voisins';
  if n >= 3 and exists (
       select 1 from sommets_village s where s.village_uid = v.uid and 1 <> (
         select count(*) from troncons_village w where w.village_uid = v.uid
            and case when w.sommet_debut < w.sommet_fin then s.num >= w.sommet_debut and s.num < w.sommet_fin
                     else s.num >= w.sommet_debut or s.num < w.sommet_fin end)) then
    texte := 'Le tour du village n''est pas complet : une partie de la limite est sans voisin ou en a deux';
    source := 'Décret 2019-263, art. 17'; return next;
  end if;
  for x in select * from troncons_village where village_uid = v.uid order by sommet_debut loop
    t := 'B' || x.sommet_debut || ' à B' || x.sommet_fin;
    if nullif(trim(x.nom), '') is null then texte := 'Nom du voisin manquant (' || t || ')'; source := 'Décret 2019-263, art. 17'; return next; end if;
    if x.nature in ('VILLAGE','DOMAINE_PUBLIC') then
      if x.accord = 'DESACCORD' then
        texte := 'Désaccord avec ' || coalesce(x.nom, 'le voisin') || ' (' || t || ')'; source := 'Décret 2019-263, art. 13'; return next;
      elsif x.accord = 'ABSENT' then
        texte := coalesce(x.nom, 'Le voisin') || ' n''était pas là (' || t || ')'; source := 'Décret 2019-263, art. 12'; return next;
      end if;
    end if;
    if not x.pv_signe then texte := 'PV de constat non signé (' || t || ')'; source := 'Décret 2019-263, art. 14'; return next; end if;
  end loop;

  -- === Agent === (contrôles internes, pas des règles AFOR)
  famille := 'Agent'; source := 'Contrôle interne'; bloquant := false;
  select count(*), max(st_distance(geom::geography, st_setsrid(st_makepoint(gps_lon, gps_lat), 4326)::geography)) into k, d
    from sommets_village where village_uid = v.uid and type_leve <> 'IMAGERIE' and gps_lon is not null
     and st_distance(geom::geography, st_setsrid(st_makepoint(gps_lon, gps_lat), 4326)::geography) > r.distance_agent_max_m;
  if k > 0 then texte := 'Agent loin de ' || k || ' borne(s), jusqu''à ' || round(d::numeric) || ' m'; return next; end if;
  select count(*) into k from sommets_village where village_uid = v.uid and type_leve <> 'IMAGERIE' and (gps_lon is null or gps_lat is null);
  if k > 0 then texte := 'Position de l''agent absente sur ' || k || ' borne(s)'; return next; end if;
  select string_agg('B' || num, ', ' order by num) into t from sommets_village where village_uid = v.uid and nullif(photo, '') is null;
  if t is not null then texte := 'Borne sans photo : ' || t; return next; end if;
end $$;
revoke execute on function foncier.motifs_village(uuid) from public, anon;
grant execute on function foncier.motifs_village(uuid) to authenticated;

drop view if exists foncier.controle_parcelles;
create view foncier.controle_parcelles with (security_invoker = true) as
select p.uid, p.num_demande, p.demandeur, p.num_piece, p.type_cf, p.mode_acces, p.date_cession, p.superficie_declaree_ha,
       p.date_constat, p.projet, p.ota, p.point_rattachement, p.agent, p.remarques, p.recu_le,
       p.validation, p.commentaire_chef, p.valide_par, p.valide_le,
       v.uid as village_uid, v.nom as village, v.sous_prefecture, v.departement, v.region,
       round((st_area(p.geom::geography) / 10000)::numeric, 4) as superficie_ha,
       round(st_perimeter(p.geom::geography)::numeric, 2) as perimetre_m,
       st_asgeojson(p.geom, 8)::json as geojson,
       (select max(s.leve_le) from foncier.sommets s where s.parcelle_uid = p.uid) as leve_le,
       m.motifs,
       case when m.bloquants > 0 then 'A_CORRIGER' when m.total > 0 then 'A_VERIFIER' else 'OK' end as controle
  from foncier.parcelles p join foncier.villages v on v.uid = p.village_uid
  cross join lateral (
    select coalesce(json_agg(json_build_object('famille', f.famille, 'bloquant', f.bloquant, 'texte', f.texte, 'source', f.source)), '[]') as motifs,
           count(*) as total, count(*) filter (where f.bloquant) as bloquants
      from foncier.motifs_parcelle(p.uid) f) m;

drop view if exists foncier.sommets_carte;
create view foncier.sommets_carte with (security_invoker = true) as
select s.uid, s.parcelle_uid, s.num, s.type_sommet, s.type_leve, s.precision_cm, s.leve_le,
       (nullif(s.photo, '') is not null) as photo_presente, st_x(s.geom) as lon, st_y(s.geom) as lat, s.gps_lon, s.gps_lat
  from foncier.sommets s;
drop view if exists foncier.villages_carte;
drop view if exists foncier.controle_villages;
create view foncier.controle_villages with (security_invoker = true) as
select v.uid, v.nom, v.sous_prefecture, v.departement, v.region, v.limite_source,
       v.validation, v.commentaire_chef, v.valide_par, v.valide_le,
       round((st_area(v.geom::geography) / 10000)::numeric, 1) as superficie_ha,
       round(st_perimeter(v.geom::geography)::numeric) as perimetre_m,
       st_asgeojson(v.geom, 8)::json as geojson, b.nb_bornes, b.agents, b.leve_le, m.motifs,
       case when v.geom is null and b.nb_bornes = 0 then 'A_LEVER'
            when m.bloquants > 0 then 'A_CORRIGER' when m.total > 0 then 'A_VERIFIER' else 'OK' end as controle
  from foncier.villages v
  cross join lateral (select count(*) as nb_bornes, string_agg(distinct s.agent, ', ') as agents, max(s.leve_le) as leve_le
                        from foncier.sommets_village s where s.village_uid = v.uid) b
  cross join lateral (
    select coalesce(json_agg(json_build_object('famille', f.famille, 'bloquant', f.bloquant, 'texte', f.texte, 'source', f.source)), '[]') as motifs,
           count(*) as total, count(*) filter (where f.bloquant) as bloquants
      from foncier.motifs_village(v.uid) f) m;
drop view if exists foncier.bornes_carte;
create view foncier.bornes_carte with (security_invoker = true) as
select s.uid, s.village_uid, s.num, s.type_sommet, s.type_leve, s.precision_cm, s.agent, s.leve_le,
       (nullif(s.photo, '') is not null) as photo_presente, st_x(s.geom) as lon, st_y(s.geom) as lat, s.gps_lon, s.gps_lat
  from foncier.sommets_village s;

drop view if exists foncier.preparations_carte;
create view foncier.preparations_carte with (security_invoker = true) as
select a.village_uid, a.etat, a.demande_le, a.calcule_le, st_x(a.position) as lon, st_y(a.position) as lat, a.resume,
       st_asgeojson(a.geom, 6)::json as geojson,
       round((st_area(a.geom::geography) / 10000)::numeric) as superficie_ha, round(st_perimeter(a.geom::geography)::numeric) as perimetre_m,
       (select coalesce(json_agg(json_build_object('num', q.num, 'libelle', q.libelle, 'lon', st_x(q.geom), 'lat', st_y(q.geom)) order by q.num), '[]')
          from foncier.points_visite q where q.village_uid = a.village_uid) as points
  from foncier.preparations a;
drop function if exists foncier.zones_autour(uuid);
drop view if exists foncier.zones_carte;
create view foncier.zones_carte with (security_invoker = true) as
select z.uid, z.village_uid, z.type, z.nom, z.officielle, z.source, st_asgeojson(st_simplifypreservetopology(z.geom, 0.00003), 5)::json as geojson from foncier.zones_sensibles z;
-- Les zones utiles à une fiche : celles du village, et les couches officielles proches de lui (pas tout le pays)
create function foncier.zones_autour(p_village uuid) returns setof foncier.zones_carte
language sql stable set search_path = foncier, extensions as $$
  with b as (select st_expand(st_extent(g)::geometry, 0.03) as cadre from (
               select geom as g from villages where uid = p_village union all select coalesce(geom, position) from preparations where village_uid = p_village
               union all select geom from parcelles where village_uid = p_village) q)
  select c.* from zones_carte c join zones_sensibles z on z.uid = c.uid
   where z.village_uid = p_village or z.officielle and z.geom && (select st_setsrid(cadre, 4326) from b)
$$;
revoke execute on function foncier.zones_autour(uuid) from public, anon;
grant execute on function foncier.zones_autour(uuid) to authenticated;

-- ---------- La décision du chef reste fiable ----------
create or replace function foncier.proteger_decision()
returns trigger language plpgsql set search_path = foncier, extensions as $$
begin
  if tg_op = 'INSERT' then
    if current_user = 'qfield_cadastre' then
      new.litige := coalesce(new.litige, false); new.cession_avec_cf := coalesce(new.cession_avec_cf, false);
      new.validation := 'A_CONTROLER'; new.commentaire_chef := null; new.valide_par := null; new.valide_le := null;
      new.geom := null; new.recu_le := now();
    end if;
    return new;
  end if;
  if (new.num_demande, new.village_uid, new.demandeur, new.num_piece, new.type_cf, new.mode_acces, new.date_cession,
      new.cession_avec_cf, new.superficie_declaree_ha, new.litige, new.litige_detail, new.date_constat, new.projet,
      new.ota, new.point_rattachement, new.agent, new.remarques) is distinct from
     (old.num_demande, old.village_uid, old.demandeur, old.num_piece, old.type_cf, old.mode_acces, old.date_cession,
      old.cession_avec_cf, old.superficie_declaree_ha, old.litige, old.litige_detail, old.date_constat, old.projet,
      old.ota, old.point_rattachement, old.agent, old.remarques) then
    new.validation := 'A_CONTROLER'; new.valide_par := null; new.valide_le := null;
  elsif current_user = 'authenticated' then
    if nullif(trim(new.commentaire_chef), '') is null and (new.validation = 'REJETEE'
       or new.validation = 'VALIDEE' and exists (select 1 from motifs_parcelle(new.uid) f where f.bloquant)) then
      raise exception 'Commentaire obligatoire pour rejeter, ou pour valider malgré une erreur';
    end if;
    select coalesce(nullif(nom, ''), email) into new.valide_par from profils where user_id = auth.uid();
    new.valide_le := now();
  end if;
  return new;
end $$;
drop trigger if exists trg_proteger_decision on foncier.parcelles;
create trigger trg_proteger_decision before insert or update on foncier.parcelles
  for each row execute function foncier.proteger_decision();

create or replace function foncier.proteger_village()
returns trigger language plpgsql set search_path = foncier, extensions as $$
begin
  if current_user = 'authenticated' then
    if new.validation = 'VALIDEE' and new.geom is null then raise exception 'Ce village n''a pas encore de limite'; end if;
    if nullif(trim(new.commentaire_chef), '') is null and (new.validation = 'REJETEE'
       or new.validation = 'VALIDEE' and exists (select 1 from motifs_village(new.uid) f where f.bloquant)) then
      raise exception 'Commentaire obligatoire pour rejeter, ou pour valider malgré une erreur';
    end if;
    select coalesce(nullif(nom, ''), email) into new.valide_par from profils where user_id = auth.uid();
    new.valide_le := now();
  end if;
  return new;
end $$;
drop trigger if exists trg_proteger_village on foncier.villages;
create trigger trg_proteger_village before update on foncier.villages for each row execute function foncier.proteger_village();

-- Champs laissés vides par le téléphone hors ligne : la base met la valeur par défaut
create or replace function foncier.completer_detail()
returns trigger language plpgsql set search_path = foncier as $$
begin
  new.uid := coalesce(new.uid, gen_random_uuid());
  if tg_table_name in ('sommets', 'sommets_village') then new.type_leve := coalesce(new.type_leve, 'GNSS');
  elsif tg_table_name = 'troncons_village' then new.accord := coalesce(new.accord, 'ABSENT'); new.pv_signe := coalesce(new.pv_signe, false);
  else new.signature := coalesce(new.signature, 'ABSENTE'); end if;
  return new;
end $$;
drop trigger if exists trg_a_completer on foncier.sommets;
create trigger trg_a_completer before insert on foncier.sommets for each row execute function foncier.completer_detail();
drop trigger if exists trg_a_completer on foncier.voisins;
create trigger trg_a_completer before insert on foncier.voisins for each row execute function foncier.completer_detail();
drop trigger if exists trg_a_completer on foncier.sommets_village;
create trigger trg_a_completer before insert on foncier.sommets_village for each row execute function foncier.completer_detail();
drop trigger if exists trg_a_completer on foncier.troncons_village;
create trigger trg_a_completer before insert on foncier.troncons_village for each row execute function foncier.completer_detail();

-- Le chef ajoute un village depuis l'appli. La limite est un GeoJSON en longitude / latitude (WGS 84).
create or replace function foncier.enregistrer_village(p_region text, p_departement text, p_sous_prefecture text, p_nom text, p_geojson json default null)
returns uuid language plpgsql security definer set search_path = foncier, extensions as $$
declare g geometry; u uuid;
begin
  if not est_chef() then raise exception 'Seul le chef peut ajouter un village'; end if;
  if trim(coalesce(p_region,'')) = '' or trim(coalesce(p_departement,'')) = '' or trim(coalesce(p_sous_prefecture,'')) = '' or trim(coalesce(p_nom,'')) = '' then
    raise exception 'Remplis les quatre noms';
  end if;
  if p_geojson is not null then
    select st_multi(st_collectionextract(st_makevalid(st_union(st_force2d(st_setsrid(st_geomfromgeojson(x), 4326)))), 3)) into g
      from unnest(case p_geojson->>'type'
        when 'FeatureCollection' then array(select (f->'geometry')::text from json_array_elements(p_geojson->'features') f)
        when 'Feature' then array[(p_geojson->'geometry')::text] else array[p_geojson::text] end) x;
    if g is null or st_isempty(g) then raise exception 'Le fichier ne contient pas de limite (polygone)'; end if;
    if not st_coveredby(g, st_makeenvelope(-8.7, 4.2, -2.4, 10.8, 4326)) then
      raise exception 'La limite est hors de Côte d''Ivoire : exporte le fichier en WGS 84 (EPSG:4326)';
    end if;
    if exists (select 1 from villages v join sommets_village s on s.village_uid = v.uid where v.sous_prefecture = trim(p_sous_prefecture) and v.nom = trim(p_nom)) then
      raise exception 'Les agents ont déjà levé des bornes pour ce village : le fichier effacerait leur travail';
    end if;
  end if;
  insert into villages (region, departement, sous_prefecture, nom, geom, limite_source)
  values (trim(p_region), trim(p_departement), trim(p_sous_prefecture), trim(p_nom), g, case when g is not null then 'FICHIER' end)
  on conflict (sous_prefecture, nom) do update set region = excluded.region, departement = excluded.departement,
    geom = coalesce(excluded.geom, villages.geom), limite_source = coalesce(excluded.limite_source, villages.limite_source),
    -- une nouvelle limite doit être validée à nouveau
    validation = case when excluded.geom is null then villages.validation else 'A_CONTROLER' end,
    valide_par = case when excluded.geom is null then villages.valide_par end, valide_le = case when excluded.geom is null then villages.valide_le end
  returning uid into u;
  return u;
end $$;
revoke execute on function foncier.enregistrer_village(text, text, text, text, json) from public, anon;
grant execute on function foncier.enregistrer_village(text, text, text, text, json) to authenticated;

-- Journal des décisions : rien ne s'efface
create table if not exists foncier.journal_decisions (
  id bigint generated always as identity primary key,
  parcelle_uid uuid not null, num_demande text not null,
  avant text, apres text not null, commentaire text, par text, le timestamptz not null default now()
);
create or replace function foncier.noter_decision()
returns trigger language plpgsql security definer set search_path = foncier as $$
begin
  insert into journal_decisions (parcelle_uid, num_demande, avant, apres, commentaire, par)
  values (new.uid, new.num_demande, old.validation, new.validation, new.commentaire_chef, new.valide_par);
  return null;
end $$;
drop trigger if exists trg_noter_decision on foncier.parcelles;
create trigger trg_noter_decision after update on foncier.parcelles for each row
  when (old.validation is distinct from new.validation) execute function foncier.noter_decision();

create or replace function foncier.noter_decision_village()
returns trigger language plpgsql security definer set search_path = foncier as $$
begin
  insert into journal_decisions (parcelle_uid, num_demande, avant, apres, commentaire, par)
  values (new.uid, 'Village ' || new.nom, old.validation, new.validation, new.commentaire_chef, new.valide_par);
  return null;
end $$;
drop trigger if exists trg_noter_decision on foncier.villages;
create trigger trg_noter_decision after update on foncier.villages for each row
  when (old.validation is distinct from new.validation) execute function foncier.noter_decision_village();

-- Chercher un village par son nom, sans se soucier des accents ni des tirets
create or replace function foncier.simplifier(t text) returns text language sql immutable as
$$ select regexp_replace(translate(lower(trim(t)), 'àâäáãéèêëíìîïóòôöõúùûüçñ’', 'aaaaaeeeeiiiiooooouuuucn'''), '[^a-z0-9]+', ' ', 'g') $$;
create or replace function foncier.chercher_localite(p_nom text)
returns table (id text, nom text, type text, departement text, region text, lon double precision, lat double precision)
language sql stable set search_path = foncier, extensions as $$
  select l.id, l.nom, l.type, l.departement, l.region, st_x(l.geom), st_y(l.geom) from localites l
   where length(trim(p_nom)) >= 2 and position(simplifier(p_nom) in simplifier(l.nom)) > 0
   order by position(simplifier(p_nom) in simplifier(l.nom)), length(l.nom), l.type = 'hamlet', l.nom limit 15
$$;
revoke execute on function foncier.chercher_localite(text) from public, anon;
grant execute on function foncier.chercher_localite(text) to authenticated;

create or replace function foncier.demander_preparation(p_village uuid, p_lon double precision, p_lat double precision)
returns void language plpgsql security definer set search_path = foncier, extensions as $$
begin
  if not est_chef() then raise exception 'Seul le chef peut le demander'; end if;
  if p_lon is null or p_lat is null or not (p_lon between -8.7 and -2.4 and p_lat between 4.2 and 10.8) then raise exception 'Cette position est hors de Côte d''Ivoire'; end if;
  insert into preparations (village_uid, position) values (p_village, st_setsrid(st_makepoint(p_lon, p_lat), 4326))
  on conflict (village_uid) do update set position = excluded.position, etat = 'DEMANDEE', demande_le = now();
end $$;
revoke execute on function foncier.demander_preparation(uuid, double precision, double precision) from public, anon;
grant execute on function foncier.demander_preparation(uuid, double precision, double precision) to authenticated;

-- Le chef charge une couche officielle (GeoJSON en WGS 84). Elle remplace la précédente du même type.
create or replace function foncier.enregistrer_zones(p_type text, p_source text, p_geojson json)
returns int language plpgsql security definer set search_path = foncier, extensions as $$
declare n int;
begin
  if not est_chef() then raise exception 'Seul le chef peut charger une couche'; end if;
  if p_type is null or p_type not in ('FORET','PROTEGE','MINE') then raise exception 'Type de couche inconnu'; end if;
  if nullif(trim(p_source), '') is null then raise exception 'Écris qui a donné ce fichier'; end if;
  if p_geojson->>'type' is distinct from 'FeatureCollection' then raise exception 'Le fichier doit être une couche GeoJSON'; end if;
  create temp table lues on commit drop as
    select (select e.value from json_each_text(f->'properties') e where lower(e.key) in ('nom','name','libelle','nom_foret','designation','titulaire','code') and nullif(trim(e.value), '') is not null
             order by array_position(array['nom','name','libelle','nom_foret','designation','titulaire','code'], lower(e.key)) limit 1) as nom,
           st_multi(st_collectionextract(st_makevalid(st_force2d(st_setsrid(st_geomfromgeojson((f->'geometry')::text), 4326))), 3)) as geom
      from json_array_elements(p_geojson->'features') f where f->>'geometry' is not null;
  delete from lues where geom is null or st_isempty(geom);
  select count(*) into n from lues;
  if n = 0 then raise exception 'Le fichier ne contient aucune zone (polygone)'; end if;
  if exists (select 1 from lues where not geom && st_makeenvelope(-8.7, 4.2, -2.4, 10.8, 4326)) then
    raise exception 'Une zone est hors de Côte d''Ivoire : exporte le fichier en WGS 84 (EPSG:4326)';
  end if;
  delete from zones_sensibles where officielle and type = p_type;
  insert into zones_sensibles (type, nom, officielle, source, geom) select p_type, l.nom, true, trim(p_source), l.geom from lues l;
  drop table lues;
  return n;
end $$;
revoke execute on function foncier.enregistrer_zones(text, text, json) from public, anon;
grant execute on function foncier.enregistrer_zones(text, text, json) to authenticated;

-- ---------- Droits ----------
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'qfield_cadastre') then
    create role qfield_cadastre nologin;   -- donne-lui un mot de passe dans Supabase, jamais dans ce fichier
  end if;
end $$;
do $$
declare t text;
begin
  foreach t in array array['ref_limites','regles_controle','villages','parcelles','sommets','voisins','sommets_village','troncons_village','profils','journal_decisions',
    'localites','preparations','points_visite','zones_sensibles'] loop
    execute format('alter table foncier.%I enable row level security', t);
    execute format('revoke all on foncier.%I from anon, authenticated', t);
    execute format('grant select on foncier.%I to authenticated', t);
    execute format('drop policy if exists lecture on foncier.%I', t);
  end loop;
end $$;
create policy lecture on foncier.ref_limites for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.regles_controle for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.villages for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.sommets_village for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.troncons_village for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.localites for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.preparations for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.points_visite for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.zones_sensibles for select to authenticated using (est_chef() or mon_agent() is not null);
create policy lecture on foncier.parcelles for select to authenticated using (est_chef() or agent = mon_agent());
create policy lecture on foncier.sommets for select to authenticated
  using (exists (select 1 from foncier.parcelles p where p.uid = parcelle_uid));
create policy lecture on foncier.voisins for select to authenticated
  using (exists (select 1 from foncier.parcelles p where p.uid = parcelle_uid));
create policy lecture on foncier.profils for select to authenticated using (user_id = auth.uid() or est_chef());
create policy lecture on foncier.journal_decisions for select to authenticated using (est_chef());

grant update (validation, commentaire_chef) on foncier.parcelles to authenticated;
drop policy if exists decision on foncier.parcelles;
create policy decision on foncier.parcelles for update to authenticated using (est_chef()) with check (est_chef());
grant update (validation, commentaire_chef) on foncier.villages to authenticated;
drop policy if exists decision on foncier.villages;
create policy decision on foncier.villages for update to authenticated using (est_chef()) with check (est_chef());
grant update (nom, role, actif, agent) on foncier.profils to authenticated;
drop policy if exists equipe on foncier.profils;
create policy equipe on foncier.profils for update to authenticated using (est_chef()) with check (est_chef());
grant update on foncier.regles_controle to authenticated;
drop policy if exists reglage on foncier.regles_controle;
create policy reglage on foncier.regles_controle for update to authenticated using (est_chef()) with check (est_chef());

revoke all on foncier.controle_parcelles, foncier.sommets_carte, foncier.controle_villages, foncier.bornes_carte,
  foncier.preparations_carte, foncier.zones_carte from anon, authenticated;
grant select on foncier.controle_parcelles, foncier.sommets_carte, foncier.controle_villages, foncier.bornes_carte,
  foncier.preparations_carte, foncier.zones_carte to authenticated;

-- QField : saisir et corriger, jamais décider ni supprimer une parcelle
alter role qfield_cadastre set search_path = foncier, extensions;   -- sinon QGIS ne trouve pas PostGIS
grant usage on schema foncier, extensions to qfield_cadastre;
grant select on foncier.ref_limites, foncier.villages, foncier.parcelles, foncier.sommets, foncier.voisins,
  foncier.sommets_village, foncier.troncons_village, foncier.preparations, foncier.points_visite, foncier.zones_sensibles to qfield_cadastre;
grant insert on foncier.parcelles to qfield_cadastre;  -- les champs de décision sont remis à zéro par trg_proteger_decision
grant update (num_demande, village_uid, demandeur, num_piece, type_cf, mode_acces, date_cession, cession_avec_cf,
  superficie_declaree_ha, litige, litige_detail, date_constat, projet, ota, point_rattachement, agent, remarques)
  on foncier.parcelles to qfield_cadastre;
grant insert, update, delete on foncier.sommets, foncier.voisins, foncier.sommets_village, foncier.troncons_village to qfield_cadastre;
do $$
declare t text;
begin
  foreach t in array array['ref_limites','villages','parcelles','sommets','voisins','sommets_village','troncons_village',
    'preparations','points_visite','zones_sensibles'] loop
    execute format('drop policy if exists terrain on foncier.%I', t);
    execute format('create policy terrain on foncier.%I to qfield_cadastre using (true) with check (true)', t);
  end loop;
end $$;
