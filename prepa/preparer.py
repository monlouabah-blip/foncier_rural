"""Prépare les villages demandés dans l'appli : limite proposée, points à visiter et zones sensibles autour.

    SUPABASE_DB_URL=... python prepa/preparer.py
Les journaux de GitHub sont publics : on n'y écrit ni nom de village ni position.
"""
import json
import os
import sys

import psycopg
import shapely
from shapely import wkb

import calcul

SOURCE = "Overture / OpenStreetMap"


def charger_localites(cx):
    lignes = list(calcul.localites())
    if len(lignes) < 5000:
        sys.exit("Liste des villages incomplète : on garde l'ancienne")
    with cx.transaction(), cx.cursor() as c:
        c.execute("delete from foncier.localites")
        c.executemany("insert into foncier.localites (id, nom, type, departement, region, geom) values "
                      "(%s, %s, %s, %s, %s, extensions.st_setsrid(extensions.st_makepoint(%s, %s), 4326)) on conflict (id) do nothing", lignes)
    print(len(lignes), "villages et hameaux connus")


def multi(g):
    """Une ligne ou un polygone « multi », comme QGIS le demande. None si la forme n'est qu'un point."""
    morceaux = [m for m in getattr(g, "geoms", [g]) if m.geom_type in ("Polygon", "LineString") and not m.is_empty]
    surfaces = [m for m in morceaux if m.geom_type == "Polygon"]
    if surfaces:
        return shapely.MultiPolygon(surfaces)
    return shapely.MultiLineString(morceaux) if morceaux else None


def preparer(cx, uid, nom, lon, lat, demande_le):
    voisins = cx.execute(
        "select nom, extensions.st_x(geom), extensions.st_y(geom) from foncier.localites where type <> 'hamlet' "
        "and abs(extensions.st_x(geom) - %(x)s) < 0.12 and abs(extensions.st_y(geom) - %(y)s) < 0.12 "
        # le village lui-même, ou un point tout proche : ce n'est pas un voisin
        "and extensions.st_distance(geom::extensions.geography, extensions.st_setsrid(extensions.st_makepoint(%(x)s, %(y)s), 4326)::extensions.geography) > 500",
        {"x": lon, "y": lat}).fetchall()
    fixes = [(n, wkb.loads(bytes(g))) for n, g in cx.execute(
        "select nom, extensions.st_asbinary(geom) from foncier.villages where uid <> %s and validation = 'VALIDEE' and geom is not null "
        "and extensions.st_dwithin(geom, extensions.st_setsrid(extensions.st_makepoint(%s, %s), 4326), 0.12)", (uid, lon, lat)).fetchall()]
    r = calcul.preparer(lon, lat, [(nom, lon, lat), *voisins], fixes)
    limite = shapely.MultiPolygon([r["limite"]])
    resume = {k: r[k] for k in ("voisins", "occupation", "part_eau", "bord_lointain_m")}
    with cx.transaction(), cx.cursor() as c:
        # Si le chef a changé la position pendant le calcul, on laisse sa nouvelle demande en attente
        c.execute("update foncier.preparations set etat = 'PRETE', calcule_le = now(), resume = %s, geom = extensions.st_geomfromwkb(%s, 4326) "
                  "where village_uid = %s and demande_le = %s", (json.dumps(resume), limite.wkb, uid, demande_le))
        if not c.rowcount:
            return False
        c.execute("delete from foncier.points_visite where village_uid = %s", (uid,))
        c.executemany("insert into foncier.points_visite (village_uid, num, libelle, geom) values (%s, %s, %s, extensions.st_setsrid(extensions.st_makepoint(%s, %s), 4326))",
                      [(uid, i, t, x, y) for i, (t, x, y) in enumerate(r["points"], 1)])
        c.execute("delete from foncier.zones_sensibles where village_uid = %s", (uid,))
        c.executemany("insert into foncier.zones_sensibles (village_uid, type, nom, officielle, source, geom) values (%s, %s, %s, false, %s, extensions.st_geomfromwkb(%s, 4326))",
                      [(uid, t, n, SOURCE, m.wkb) for t, n, g in r["zones"] if (m := multi(g))])
    return True


def main():
    ok = True
    # Une transaction par étape : le pooler de Supabase ne garde pas de connexion longue ouverte pour rien
    with psycopg.connect(os.environ["SUPABASE_DB_URL"], autocommit=True, prepare_threshold=None) as cx:
        if not cx.execute("select count(*) from foncier.localites").fetchone()[0] or os.environ.get("LOCALITES") == "true":
            charger_localites(cx)
        demandes = cx.execute("select a.village_uid, v.nom, extensions.st_x(a.position), extensions.st_y(a.position), a.demande_le from foncier.preparations a "
                              "join foncier.villages v on v.uid = a.village_uid where a.etat = 'DEMANDEE' order by a.demande_le limit 15").fetchall()
        for i, d in enumerate(demandes, 1):
            try:
                print(f"Village {i} sur {len(demandes)} :", "prêt" if preparer(cx, *d) else "position changée pendant le calcul, à refaire")
            except Exception as x:   # un village en échec ne bloque pas les autres
                ok = False
                print(f"Village {i} sur {len(demandes)} : échec ({type(x).__name__})")
                cx.execute("update foncier.preparations set etat = 'ERREUR' where village_uid = %s and demande_le = %s", (d[0], d[4]))
        print(len(demandes), "demande(s)")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
