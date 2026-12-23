"""Crée le projet QField « foncier_rural.qgz », branché sur la base en ligne.

Le projet ne contient AUCUN mot de passe : il utilise le service PostgreSQL « foncier »,
dont les informations sont gardées dans les secrets de QFieldCloud.

    python3 creer_projet.py [dossier_de_sortie]      (avec le Python de QGIS)
"""
import os
import sys

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
from qgis.core import (  # noqa: E402
    QgsApplication, QgsAttributeEditorContainer, QgsAttributeEditorField, QgsCategorizedSymbolRenderer, QgsCoordinateReferenceSystem,
    QgsDefaultValue, QgsEditFormConfig, QgsEditorWidgetSetup, QgsFieldConstraints, QgsFillSymbol, QgsLineSymbol, QgsMarkerSymbol,
    QgsPalLayerSettings, QgsProject, QgsRasterLayer, QgsRectangle, QgsReferencedRectangle, QgsRendererCategory, QgsRuleBasedRenderer,
    QgsVectorLayer, QgsVectorLayerSimpleLabeling)

SORTIE = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
VERT, ORANGE = "#009E60", "#F38030"

app = QgsApplication([], False)
app.initQgis()
projet = QgsProject.instance()
projet.setCrs(QgsCoordinateReferenceSystem("EPSG:4326"))
projet.setTitle("Foncier rural")


def couche(table, nom, geom=None, type_geom=None, cle="uid", filtre=""):
    uri = f"service='foncier' key='{cle}' checkPrimaryKeyUnicity='0' "
    if geom:
        uri += f"srid=4326 type={type_geom} "
    uri += f'table="foncier"."{table}"' + (f" ({geom})" if geom else "") + (f" sql={filtre}" if filtre else "")
    c = QgsVectorLayer(uri, nom, "postgres")
    if not c.isValid():
        sys.exit(f"Couche {table} illisible : le service « foncier » est-il configuré ?\n{c.error().message()}")
    projet.addMapLayer(c)
    c.setCustomProperty("QFieldSync/cloud_action", "offline")
    c.setCustomProperty("QFieldSync/action", "offline")
    return c


def champ(c, nom, alias=None, widget=None, config=None, defaut=None, maj=False, obligatoire=False, regle=None, aide="", garder=False):
    i = c.fields().indexOf(nom)
    assert i >= 0, f"{c.name()} : champ {nom} absent"
    if alias:
        c.setFieldAlias(i, alias)
    if widget:
        c.setEditorWidgetSetup(i, QgsEditorWidgetSetup(widget, config or {}))
    if defaut:
        c.setDefaultValueDefinition(i, QgsDefaultValue(defaut, maj))
    if obligatoire:
        c.setFieldConstraint(i, QgsFieldConstraints.ConstraintNotNull, QgsFieldConstraints.ConstraintStrengthHard)
    if regle:
        c.setConstraintExpression(i, regle, aide)
        c.setFieldConstraint(i, QgsFieldConstraints.ConstraintExpression, QgsFieldConstraints.ConstraintStrengthHard)
    if garder:                                   # QField reprend la dernière valeur saisie
        f = c.editFormConfig()
        f.setReuseLastValue(i, True)
        c.setEditFormConfig(f)


def formulaire(c, onglets):
    f = c.editFormConfig()
    f.setLayout(QgsEditFormConfig.TabLayout)
    f.clearTabs()
    for titre, champs in onglets:
        boite = QgsAttributeEditorContainer(titre, f.invisibleRootContainer())
        for n in champs:
            boite.addChildElement(QgsAttributeEditorField(n, c.fields().indexOf(n), boite))
        f.addTab(boite)
    c.setEditFormConfig(f)


def liste(*paires):
    return {"map": [{t: v} for t, v in paires]}


def relation(c, valeur, cle="uid", filtre=""):
    return {"Layer": c.id(), "LayerName": c.name(), "Key": cle, "Value": valeur, "AllowNull": False, "OrderByValue": True,
            "FilterExpression": filtre, "UseCompleter": False, "AllowMulti": False}


OUI_NON = {"CheckedState": "", "UncheckedState": ""}
DATE = {"field_format": "yyyy-MM-dd", "display_format": "dd/MM/yyyy", "calendar_popup": True, "allow_null": True}

villages = couche("villages", "Villages", "geom", "MultiPolygon")
bornes_v = couche("sommets_village", "A. Bornes du village", "geom", "Point")
voisins_v = couche("troncons_village", "B. Voisins du village")
limites = couche("ref_limites", "Types de limite", cle="code")
parcelles = couche("parcelles", "1. Parcelles")
sommets = couche("sommets", "2. Sommets", "geom", "Point")
voisins = couche("voisins", "3. Voisins")
# Lecture seule : ce que le satellite et les cartes proposent, visible hors ligne
points_visite = couche("points_visite", "Points à visiter", "geom", "Point")
proposees = couche("preparations", "Limite proposée (hypothèse)", "geom", "MultiPolygon", cle="village_uid")
zones_l = couche("zones_sensibles", "Rivières et routes", "geom", "MultiLineString", filtre="GeometryType(geom) = 'MULTILINESTRING'")
zones_p = couche("zones_sensibles", "Eaux, forêts et permis", "geom", "MultiPolygon", filtre="GeometryType(geom) = 'MULTIPOLYGON'")

UID = "uuid('WithoutBraces')"
AGENT = "coalesce(@cloud_username, @user_full_name, 'inconnu')"
ACC = "@position_horizontal_accuracy"
NUMERO = {"Min": 1, "Max": 9999, "Step": 1, "AllowNull": False, "Style": "SpinBox"}
METHODE = liste(("GNSS", "GNSS"), ("Terrestre", "TERRESTRE"), ("Imagerie", "IMAGERIE"))
PHOTO = {"DocumentViewer": 1, "DocumentViewerHeight": 300, "FileWidget": True, "FileWidgetButton": True, "RelativeStorage": 1, "StorageMode": 0}
PRECISION = {"Min": 0, "Max": 100000, "Step": 1, "Precision": 0, "AllowNull": True, "Style": "SpinBox"}

# ---------------------------------------------------------------- Étape 1 : la limite du village
choix_village = relation(villages, "nom")
champ(bornes_v, "uid", widget="Hidden", defaut=UID)
champ(bornes_v, "village_uid", "Village", "ValueRelation", choix_village, obligatoire=True, garder=True)
champ(bornes_v, "num", "Numéro de la borne (sens des aiguilles d'une montre)", "Range", NUMERO,
      f"coalesce(aggregate('{bornes_v.id()}', 'max', \"num\", \"village_uid\" = attribute(@parent, 'village_uid')), 0) + 1", obligatoire=True)
champ(bornes_v, "type_sommet", "Type de borne", "ValueMap",
      liste(("Borne sur la limite", "BL"), ("Une borne témoin, d'un seul côté", "BT1"), ("Deux bornes témoins, une de chaque côté", "BT2")), "'BL'", obligatoire=True)
champ(bornes_v, "photo", "Photo de la borne", "ExternalResource", PHOTO, regle="length(\"photo\") > 0", aide="Prends la borne en photo")
champ(bornes_v, "precision_cm", "Précision (cm)", "Range", PRECISION, f"round({ACC} * 100)")
champ(bornes_v, "type_leve", "Méthode de levé", "ValueMap", METHODE, "'GNSS'", obligatoire=True)
champ(bornes_v, "point_rattachement", "Borne géodésique ou station CORS", obligatoire=True, garder=True)
champ(bornes_v, "agent", "Agent", "TextEdit", {}, AGENT, obligatoire=True)
champ(bornes_v, "leve_le", widget="Hidden", defaut="now()")
champ(bornes_v, "gps_lon", widget="Hidden", defaut="x(@gnss_coordinate)")
champ(bornes_v, "gps_lat", widget="Hidden", defaut="y(@gnss_coordinate)")
f = bornes_v.editFormConfig()
f.setReadOnly(bornes_v.fields().indexOf("agent"), True)
bornes_v.setEditFormConfig(f)
formulaire(bornes_v, [("Borne", ["village_uid", "num", "type_sommet", "photo", "precision_cm", "type_leve", "point_rattachement", "agent"])])
bornes_v.setDisplayExpression("'B' || \"num\"")

champ(voisins_v, "uid", widget="Hidden", defaut=UID)
champ(voisins_v, "village_uid", "Village", "ValueRelation", choix_village, obligatoire=True, garder=True)
champ(voisins_v, "sommet_debut", "De la borne n°", "Range", NUMERO, obligatoire=True)
champ(voisins_v, "sommet_fin", "À la borne n°", "Range", NUMERO, obligatoire=True)
champ(voisins_v, "nature", "Qu'y a-t-il de l'autre côté ?", "ValueMap",
      liste(("Un autre village", "VILLAGE"), ("Un domaine de l'État ou d'une commune", "DOMAINE_PUBLIC"), ("Un cours d'eau", "COURSDEAU"), ("Une forêt", "FORET")),
      "'VILLAGE'", obligatoire=True)
champ(voisins_v, "nom", "Nom du village, du domaine, du cours d'eau ou de la forêt", obligatoire=True, regle="length(trim(\"nom\")) > 0", aide="Nom obligatoire")
champ(voisins_v, "accord", "Le voisin est-il d'accord sur la limite ?", "ValueMap",
      liste(("Oui", "ACCORD"), ("Non, désaccord", "DESACCORD"), ("Il n'est pas venu", "ABSENT")), "'ABSENT'", obligatoire=True)
champ(voisins_v, "pv_signe", "Le PV de constat est signé", "CheckBox", OUI_NON, "false")
champ(voisins_v, "date_pv", "Date du PV", "DateTime", DATE, regle="not coalesce(\"pv_signe\", false) or \"date_pv\" is not null", aide="Date obligatoire si le PV est signé")
champ(voisins_v, "photo_pv", "Photo du PV", "ExternalResource", PHOTO)
champ(voisins_v, "remarques", "Remarques", "TextEdit", {"IsMultiline": True})
formulaire(voisins_v, [("Voisin", ["village_uid", "sommet_debut", "sommet_fin", "nature", "nom", "accord", "pv_signe", "date_pv", "photo_pv", "remarques"])])
voisins_v.setDisplayExpression("\"nom\"")

# ---------------------------------------------------------------- Étape 2 : 1. Parcelle
champ(parcelles, "uid", widget="Hidden", defaut=UID)
champ(parcelles, "num_demande", "Numéro de la demande", obligatoire=True, regle="length(trim(\"num_demande\")) > 0", aide="Numéro obligatoire")
champ(parcelles, "village_uid", "Village", "ValueRelation", relation(villages, "nom"), obligatoire=True, garder=True)
champ(parcelles, "demandeur", "Nom et prénoms du demandeur", obligatoire=True)
champ(parcelles, "num_piece", "Numéro de la pièce d'identité", obligatoire=True)
champ(parcelles, "type_cf", "Type de certificat", "ValueMap", liste(("Individuel", "INDIVIDUEL"), ("Collectif", "COLLECTIF")), "'INDIVIDUEL'", obligatoire=True)
champ(parcelles, "mode_acces", "Comment a-t-il eu la terre ?", "ValueMap",
      liste(("Héritage", "HERITAGE"), ("Achat", "ACHAT"), ("Don", "DON"), ("Autre", "AUTRE")), obligatoire=True)
champ(parcelles, "date_cession", "Date de l'achat ou du don", "DateTime", DATE,
      regle="\"mode_acces\" not in ('ACHAT','DON') or \"date_cession\" is not null", aide="Date obligatoire pour un achat ou un don")
champ(parcelles, "cession_avec_cf", "La terre avait déjà un certificat foncier", "CheckBox", OUI_NON, "false")
champ(parcelles, "superficie_declaree_ha", "Superficie déclarée (ha)", "Range", {"Min": 0, "Max": 100000, "Step": 0.1, "Precision": 2, "AllowNull": True, "Style": "SpinBox"})
champ(parcelles, "litige", "Il y a un litige", "CheckBox", OUI_NON, "false")
champ(parcelles, "litige_detail", "Quel litige ?", "TextEdit", {"IsMultiline": True},
      regle="not coalesce(\"litige\", false) or length(trim(\"litige_detail\")) > 0", aide="Décris le litige")
champ(parcelles, "date_constat", "Date du PV de constat des limites", "DateTime", DATE, "to_date(now())")
champ(parcelles, "projet", "Projet", garder=True)
champ(parcelles, "ota", "Opérateur technique agréé", obligatoire=True, garder=True)
champ(parcelles, "point_rattachement", "Borne géodésique ou station CORS", obligatoire=True, garder=True)
champ(parcelles, "agent", "Agent", "TextEdit", {}, AGENT, obligatoire=True)
champ(parcelles, "remarques", "Remarques", "TextEdit", {"IsMultiline": True})
for n in ("geom", "recu_le", "validation", "valide_par", "valide_le", "commentaire_chef"):
    champ(parcelles, n, widget="Hidden")
f = parcelles.editFormConfig()
f.setReadOnly(parcelles.fields().indexOf("agent"), True)
parcelles.setEditFormConfig(f)
formulaire(parcelles, [
    ("Demande", ["num_demande", "village_uid", "demandeur", "num_piece", "type_cf"]),
    ("Droits", ["mode_acces", "date_cession", "cession_avec_cf", "litige", "litige_detail"]),
    ("Levé", ["date_constat", "superficie_declaree_ha", "projet", "ota", "point_rattachement", "agent", "remarques"])])
parcelles.setDisplayExpression("\"num_demande\" || ' - ' || \"demandeur\"")

# ---------------------------------------------------------------- 2. Sommets
choix_parcelle = relation(parcelles, "num_demande")
champ(sommets, "uid", widget="Hidden", defaut=UID)
champ(sommets, "parcelle_uid", "Parcelle", "ValueRelation", choix_parcelle, obligatoire=True, garder=True)
champ(sommets, "num", "Numéro du sommet (sens des aiguilles d'une montre)", "Range",
      NUMERO,
      f"coalesce(aggregate('{sommets.id()}', 'max', \"num\", \"parcelle_uid\" = attribute(@parent, 'parcelle_uid')), 0) + 1",
      obligatoire=True)
champ(sommets, "type_sommet", "Y a-t-il une borne ?", "ValueMap", liste(("Oui, borne posée", "BL"), ("Non", "NB")), obligatoire=True)
champ(sommets, "type_leve", "Méthode de levé", "ValueMap", METHODE, "'GNSS'", obligatoire=True)
champ(sommets, "precision_cm", "Précision (cm)", "Range", PRECISION, f"round({ACC} * 100)")
champ(sommets, "photo", "Photo de la borne", "ExternalResource", PHOTO,
      regle="coalesce(\"type_sommet\", '') <> 'BL' or length(\"photo\") > 0",
      aide="Prends la borne en photo")
champ(sommets, "leve_le", widget="Hidden", defaut="now()")
champ(sommets, "gps_lon", widget="Hidden", defaut="x(@gnss_coordinate)")
champ(sommets, "gps_lat", widget="Hidden", defaut="y(@gnss_coordinate)")
formulaire(sommets, [("Sommet", ["parcelle_uid", "num", "type_sommet", "photo", "precision_cm", "type_leve"])])
sommets.setDisplayExpression("'S' || \"num\"")

# ---------------------------------------------------------------- 3. Voisins
champ(voisins, "uid", widget="Hidden", defaut=UID)
champ(voisins, "parcelle_uid", "Parcelle", "ValueRelation", choix_parcelle, obligatoire=True, garder=True)
champ(voisins, "sommet_debut", "Du sommet n°", "Range", NUMERO, obligatoire=True)
champ(voisins, "sommet_fin", "Au sommet n°", "Range", NUMERO, obligatoire=True)
champ(voisins, "nature", "Qu'y a-t-il de l'autre côté ?", "ValueRelation", relation(limites, "libelle", "code"), "'PARCELLE'", obligatoire=True)
champ(voisins, "nom", "Nom du voisin, de la route ou du cours d'eau", regle="\"nature\" = 'BANDE_HT' or length(trim(\"nom\")) > 0", aide="Nom obligatoire")
champ(voisins, "position", "Côté", "ValueMap", liste(("Nord", "NORD"), ("Sud", "SUD"), ("Est", "EST"), ("Ouest", "OUEST")))
champ(voisins, "signature", "Le voisin a-t-il signé le PV ?", "ValueMap",
      liste(("Oui", "SIGNEE"), ("Non, formulaire de carence fait", "CARENCE"), ("Non, ou pas demandé", "ABSENTE")), "'ABSENTE'", obligatoire=True)
formulaire(voisins, [("Voisin", ["parcelle_uid", "sommet_debut", "sommet_fin", "nature", "nom", "position", "signature"])])
voisins.setDisplayExpression("\"nom\"")

# ---------------------------------------------------------------- Apparence
villages.setReadOnly(True)
limites.setReadOnly(True)
for c in (points_visite, proposees, zones_l, zones_p):
    c.setReadOnly(True)
proposees.renderer().setSymbol(QgsFillSymbol.createSimple({"style": "no", "outline_color": ORANGE, "outline_width": "0.7", "outline_style": "dot"}))
points_visite.renderer().setSymbol(QgsMarkerSymbol.createSimple({"name": "circle", "color": "#ffffff", "outline_color": "#000000", "outline_width": "0.5", "size": "5.5"}))
points_visite.setDisplayExpression("\"num\" || '. ' || \"libelle\"")
COULEUR = {"EAU": "#2166ac", "MER": "#2166ac", "ROUTE": "#666666", "FORET": "#1b7837", "PROTEGE": "#1b7837", "MINE": "#762a83"}
for c, types in ((zones_l, ("EAU", "MER", "ROUTE", "MINE", "PROTEGE", "FORET")), (zones_p, tuple(COULEUR))):
    c.setRenderer(QgsCategorizedSymbolRenderer("type", [QgsRendererCategory(
        t, QgsLineSymbol.createSimple({"line_color": COULEUR[t], "line_width": "0.6"}) if c is zones_l else
        QgsFillSymbol.createSimple({"color": COULEUR[t] + "30", "outline_color": COULEUR[t], "outline_width": "0.6"}), t.capitalize()) for t in types]))
    c.setDisplayExpression("coalesce(\"nom\", \"type\")")
villages.renderer().setSymbol(QgsFillSymbol.createSimple({"style": "no", "outline_color": ORANGE, "outline_width": "0.8", "outline_style": "dash"}))
base = QgsRuleBasedRenderer.Rule(None)
for nom, filtre, sym in (("Borne", "\"type_sommet\" = 'BL'", {"name": "square", "color": "#ffffff", "outline_color": VERT, "outline_width": "0.8", "size": "4"}),
                         ("Sans borne", "ELSE", {"name": "circle", "color": VERT, "outline_color": "#ffffff", "size": "2.6"})):
    base.appendChild(QgsRuleBasedRenderer.Rule(QgsMarkerSymbol.createSimple(sym), filterExp=filtre, label=nom))
sommets.setRenderer(QgsRuleBasedRenderer(base))
bornes_v.renderer().setSymbol(QgsMarkerSymbol.createSimple({"name": "square", "color": ORANGE, "outline_color": "#333333", "outline_width": "0.6", "size": "4.5"}))
for c, lettre in ((sommets, "S"), (bornes_v, "B"), (points_visite, "")):
    etiq = QgsPalLayerSettings()
    etiq.fieldName, etiq.isExpression = f"'{lettre}' || \"num\"", True
    fmt = etiq.format()
    fmt.setSize(11)
    tampon = fmt.buffer()
    tampon.setEnabled(True)
    fmt.setBuffer(tampon)
    etiq.setFormat(fmt)
    c.setLabeling(QgsVectorLayerSimpleLabeling(etiq))
    c.setLabelsEnabled(True)

osm = QgsRasterLayer("type=xyz&url=https://tile.openstreetmap.org/%7Bz%7D/%7Bx%7D/%7By%7D.png&zmax=19&zmin=0&crs=EPSG3857", "OpenStreetMap", "wms")
projet.addMapLayer(osm, False)
projet.layerTreeRoot().insertLayer(-1, osm)
racine = projet.layerTreeRoot()
for i, (titre, couches) in enumerate((("Étape 1 : le village", (bornes_v, voisins_v)), ("Étape 2 : les parcelles", (parcelles, sommets, voisins)),
                                         ("Pour t'aider (à confirmer sur place)", (points_visite, proposees, zones_l, zones_p)))):
    groupe = racine.insertGroup(i, titre)
    for c in couches:
        noeud = racine.findLayer(c.id())
        groupe.addChildNode(noeud.clone())
        noeud.parent().removeChildNode(noeud)
racine.findLayer(limites.id()).setItemVisibilityChecked(False)
projet.viewSettings().setDefaultViewExtent(QgsReferencedRectangle(QgsRectangle(-8.7, 4.2, -2.4, 10.8), QgsCoordinateReferenceSystem("EPSG:4326")))

chemin = os.path.join(SORTIE, "foncier_rural.qgz")
if not projet.write(chemin):
    sys.exit("Écriture impossible : " + projet.error())
print("Projet créé :", chemin)
