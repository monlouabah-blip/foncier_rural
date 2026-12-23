"""Calcule une PREMIÈRE HYPOTHÈSE de limite de village, à partir de données ouvertes. Rien d'officiel.

Principe : partir de chaque village et avancer sur le terrain. Traverser une rivière, un marais ou une forte pente
« coûte » plus cher que marcher sur du plat. Chaque point du terrain revient au village qui l'atteint au moindre coût.
La limite suit donc souvent les cours d'eau et le relief. Elle ne connaît ni l'histoire ni les accords entre villages.
"""
import json
import math
import os

import numpy as np
import pyarrow.compute as pc
import pyarrow.dataset as ds
import pyarrow.fs as fs
import rasterio
import shapely
from pyproj import Transformer
from rasterio.features import rasterize, shapes
from rasterio.transform import from_origin
from rasterio.warp import Resampling, reproject
from shapely.ops import transform as projeter
from skimage.graph import MCP_Geometric

os.environ.setdefault("AWS_NO_SIGN_REQUEST", "YES")
os.environ.setdefault("GDAL_DISABLE_READDIR_ON_OPEN", "EMPTY_DIR")
OVERTURE = "2026-12-16.0"
PAS = 30            # taille d'une cellule, en mètres
RAYON = 12000       # on regarde le terrain à 12 km autour du village
PORTEE = 8000       # un territoire proposé ne dépasse pas 8 km depuis le village
COUT = {"riviere": 40, "ruisseau": 12, "eau": 60, "marais": 10, "pente": 0.25}   # réglages du modèle, choisis par nous
OCCUPATION = {10: "Arbres", 20: "Arbustes", 30: "Herbe", 40: "Cultures", 50: "Bâti", 60: "Sol nu", 80: "Eau", 90: "Marais", 95: "Mangrove"}
ROUTES = ("motorway", "trunk", "primary", "secondary", "tertiary", "unclassified")
PROTEGE = ("national_park", "nature_reserve", "strict_nature_reserve", "wilderness_area", "protected_landscape_seascape", "forest", "forest_reserve")


def overture(theme, genre, boite, colonnes, filtre=None):
    s3 = fs.S3FileSystem(anonymous=True, region="us-west-2", proxy_options=os.environ.get("HTTPS_PROXY"))
    d = ds.dataset(f"overturemaps-us-west-2/release/{OVERTURE}/theme={theme}/type={genre}/", filesystem=s3, format="parquet")
    o, s, e, n = boite
    f = (pc.field("bbox", "xmin") < e) & (pc.field("bbox", "xmax") > o) & (pc.field("bbox", "ymin") < n) & (pc.field("bbox", "ymax") > s)
    if filtre is not None:
        f = f & filtre
    return d.to_table(columns=[*colonnes, "names", "geometry"], filter=f).to_pylist()


def nom(x):
    return (x["names"] or {}).get("primary")


def localites():
    """Tous les villages, hameaux et villes de Côte d'Ivoire connus d'OpenStreetMap."""
    r = overture("divisions", "division", (-8.7, 4.2, -2.4, 10.8), ["id", "class", "hierarchies"],
                 (pc.field("country") == "CI") & (pc.field("subtype") == "locality"))
    for x in r:
        if not nom(x):
            continue
        parents = {h["subtype"]: h["name"] for h in (x["hierarchies"] or [[]])[0]}
        p = shapely.from_wkb(x["geometry"])
        yield x["id"], nom(x), x["class"] or "village", parents.get("county"), parents.get("region"), p.x, p.y


def tuiles_relief(boite):
    for la in range(math.floor(boite[1]), math.floor(boite[3]) + 1):
        for lo in range(math.floor(boite[0]), math.floor(boite[2]) + 1):
            n = f"Copernicus_DSM_COG_10_{'N' if la >= 0 else 'S'}{abs(la):02d}_00_{'E' if lo >= 0 else 'W'}{abs(lo):03d}_00_DEM"
            yield f"/vsicurl/https://copernicus-dem-30m.s3.amazonaws.com/{n}/{n}.tif"


def tuiles_occupation(boite):
    for la in range(math.floor(boite[1] / 3) * 3, math.floor(boite[3] / 3) * 3 + 1, 3):
        for lo in range(math.floor(boite[0] / 3) * 3, math.floor(boite[2] / 3) * 3 + 1, 3):
            n = f"{'N' if la >= 0 else 'S'}{abs(la):02d}{'E' if lo >= 0 else 'W'}{abs(lo):03d}"
            yield f"/vsicurl/https://esa-worldcover.s3.eu-central-1.amazonaws.com/v200/2021/map/ESA_WorldCover_10m_2021_v200_{n}_Map.tif"


def image(tuiles, forme, grille, crs, type_, methode):
    total = np.zeros(forme, type_)
    for t in tuiles:
        with rasterio.open(t) as src:
            b = np.zeros(forme, type_)
            reproject(rasterio.band(src, 1), b, dst_transform=grille, dst_crs=crs, resampling=methode)
            total = np.where(b != 0, b, total)
    return total


def regrouper(suite, mini=5):
    """[(voisin, début, nombre)] en tournant autour du village. Un passage de moins de 300 m est rattaché au voisin d'avant."""
    k0 = next((k for k in range(len(suite)) if suite[k] != suite[k - 1]), 0)
    suite = suite[k0:] + suite[:k0]
    t = []
    for k, v in enumerate(suite):
        if t and t[-1][0] == v:
            t[-1][2] += 1
        else:
            t.append([v, k, 1])
    while len(t) > 1 and min(x[2] for x in t) < mini:
        k = min(range(len(t)), key=lambda i: t[i][2])
        court = t.pop(k)
        t[k - 1][2] += court[2]                      # k = 0 : rattaché au dernier, le tour est fermé
        fusion = []
        for x in t:
            if fusion and fusion[-1][0] == x[0]:
                fusion[-1][2] += x[2]
            else:
                fusion.append(x)
        t = fusion
    if len(t) > 1 and t[0][0] == t[-1][0]:
        dernier = t.pop()
        t[0] = [dernier[0], dernier[1], dernier[2] + t[0][2]]
    return [(v, d + k0, n) for v, d, n in t]


def preparer(lon, lat, voisins, fixes=()):
    """voisins : [(nom, lon, lat)], le premier est le village étudié. fixes : [(nom, polygone)], limites voisines déjà validées.
    Rend la proposition, les points à visiter et les zones sensibles."""
    crs = f"EPSG:{32600 + int((lon + 180) // 6) + 1}"
    vers, retour = Transformer.from_crs(4326, crs, always_xy=True), Transformer.from_crs(crs, 4326, always_xy=True)
    x0, y0 = vers.transform(lon, lat)
    coins = [retour.transform(x0 + a, y0 + b) for a in (-RAYON, RAYON) for b in (-RAYON, RAYON)]
    boite = (min(c[0] for c in coins), min(c[1] for c in coins), max(c[0] for c in coins), max(c[1] for c in coins))
    n = 2 * RAYON // PAS
    grille = from_origin(x0 - RAYON, y0 + RAYON, PAS, PAS)

    eau = overture("base", "water", boite, ["subtype", "class"])
    routes = overture("transportation", "segment", boite, ["subtype", "class"], (pc.field("subtype") == "road") & pc.field("class").isin(ROUTES))
    protege = overture("base", "land_use", boite, ["subtype", "class"], pc.field("class").isin(PROTEGE))
    relief = image(tuiles_relief(boite), (n, n), grille, crs, "float32", Resampling.bilinear)
    sol = image(tuiles_occupation(boite), (n, n), grille, crs, "uint8", Resampling.nearest)

    # Coût pour traverser chaque cellule
    gy, gx = np.gradient(relief, PAS)
    cout = 1 + COUT["pente"] * np.degrees(np.arctan(np.hypot(gx, gy)))
    cout[sol == 80] += COUT["eau"]
    cout[np.isin(sol, (90, 95))] += COUT["marais"]
    for classes, c in ((("stream",), COUT["ruisseau"]), (("river",), COUT["riviere"])):
        g = [projeter(vers.transform, shapely.from_wkb(x["geometry"])) for x in eau if x["class"] in classes]
        if g:   # all_touched : pas de trou en diagonale par où « passer » la rivière
            cout[rasterize(g, (n, n), transform=grille, all_touched=True) == 1] += c

    # Chaque cellule va au village le moins « cher »
    departs = []
    for nv, lo, la in voisins:
        x, y = vers.transform(lo, la)
        i, j = int((y0 + RAYON - y) // PAS), int((x - x0 + RAYON) // PAS)
        if 0 <= i < n and 0 <= j < n:
            departs.append((nv, i, j))
    mieux, proprietaire = np.full((n, n), np.inf), np.zeros((n, n), "int16")
    for k, (_, i, j) in enumerate(departs):
        total, _ = MCP_Geometric(cout).find_costs([(i, j)])
        m = total < mieux
        mieux[m], proprietaire[m] = total[m], k
    for v, g in fixes:   # une limite déjà validée passe avant l'hypothèse
        proprietaire[rasterize([projeter(vers.transform, g)], (n, n), transform=grille) == 1] = len(departs)
        departs.append((v, -1, -1))
    yy, xx = np.mgrid[0:n, 0:n]
    dedans = (proprietaire == 0) & (np.hypot(yy - n / 2, xx - n / 2) * PAS <= PORTEE)
    morceaux = [shapely.geometry.shape(g) for g, v in shapes(dedans.astype("uint8"), dedans, transform=grille) if v == 1]
    centre = shapely.Point(x0, y0)
    brut = shapely.Polygon(min(morceaux, key=lambda g: g.distance(centre)).exterior)
    limite = brut.simplify(1.5 * PAS)

    # Avec qui la limite est-elle partagée ? On regarde qui possède l'autre côté, tous les 60 m
    def cote(d):
        p, q = limite.exterior.interpolate(d), limite.exterior.interpolate(d + 5 if d + 5 < limite.length else d - 5)
        l = math.hypot(q.x - p.x, q.y - p.y) or 1
        for s in (1, -1):
            a, b = p.x + s * (q.y - p.y) / l * 75, p.y - s * (q.x - p.x) / l * 75
            i, j = int((y0 + RAYON - b) // PAS), int((a - x0 + RAYON) // PAS)
            if 0 <= i < n and 0 <= j < n and proprietaire[i, j] != 0:
                return departs[proprietaire[i, j]][0]
        return None                                  # bord des 8 km : aucun voisin connu de ce côté
    suite = [cote(d) for d in np.arange(0, limite.length, 60)]
    troncons = regrouper(suite)
    longueurs = {}
    for v, _, k in troncons:
        longueurs[v] = longueurs.get(v, 0) + 60 * k
    points = []
    for t, (v, debut, k) in enumerate(troncons):
        avant = troncons[t - 1][0]
        if len(troncons) > 1:
            points.append((f"Rencontre avec {avant or 'une zone sans village connu'} et {v or 'une zone sans village connu'}", 60 * debut))
        if v and (60 * k >= 1000 or len(troncons) == 1):
            points.append((f"Milieu de la limite avec {v}", 60 * (debut + k / 2)))
    points = [(t, *retour.transform(p.x, p.y)) for t, d in points for p in [limite.exterior.interpolate(d % limite.length)]]
    m = rasterize([limite], (n, n), transform=grille) == 1
    occ = {t: round(100 * float((sol[m] == c).mean())) for c, t in OCCUPATION.items()}
    eau_len = sum(projeter(vers.transform, shapely.from_wkb(x["geometry"])).intersection(limite.exterior.buffer(60)).length
                  for x in eau if x["class"] in ("river", "stream"))

    zones = []
    for x in eau:
        g = shapely.from_wkb(x["geometry"])
        if x["class"] == "river" or (g.geom_type.endswith("Polygon") and x["subtype"] in ("lake", "reservoir", "water", "lagoon", "river")):
            zones.append(("EAU", nom(x), g))
        elif x["subtype"] == "ocean":
            zones.append(("MER", nom(x), g))
    zones += [("ROUTE", nom(x), shapely.from_wkb(x["geometry"])) for x in routes]
    zones += [("PROTEGE", nom(x), shapely.from_wkb(x["geometry"])) for x in protege]
    cadre = shapely.box(*boite)
    zones = [(t, v, z) for t, v, g in zones if not (z := shapely.make_valid(g).intersection(cadre)).is_empty]
    return {
        "limite": projeter(retour.transform, limite), "perimetre_m": round(limite.length), "superficie_ha": round(limite.area / 1e4, 1),
        "voisins": [{"nom": k, "longueur_m": v} for k, v in sorted(longueurs.items(), key=lambda t: -t[1]) if k],
        "bord_lointain_m": longueurs.get(None, 0), "points": points,
        "occupation": {k: v for k, v in sorted(occ.items(), key=lambda t: -t[1]) if v >= 1},
        "part_eau": min(100, round(100 * eau_len / limite.length)), "zones": zones, "boite": boite,
        "_cout": cout, "_relief": relief, "_proprietaire": proprietaire, "_grille": grille, "_departs": departs, "_vers": vers, "_limite": limite}


if __name__ == "__main__":
    print(json.dumps([next(localites())], ensure_ascii=False))
