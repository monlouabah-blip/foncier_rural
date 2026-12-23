"""Crée le projet QField « foncier_rural.qgz », branché sur la base en ligne.

Le projet ne contient AUCUN mot de passe : il utilise le service PostgreSQL « foncier »,
dont les informations sont gardées dans les secrets de QFieldCloud.

    python3 creer_projet.py [dossier_de_sortie]      (avec le Python de QGIS)
"""
import os
import sys

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
from qgis.core import (  # noqa: E402
    QgsApplication, QgsAttributeEditorContainer, QgsAttributeEditorField, QgsCoordinateReferenceSystem,
    QgsDefaultValue, QgsEditFormConfig, QgsEditorWidgetSetup, QgsFieldConstraints, QgsFillSymbol, QgsMarkerSymbol,
    QgsPalLayerSettings, QgsProject, QgsRasterLayer, QgsRectangle, QgsReferencedRectangle, QgsRuleBasedRenderer,
    QgsVectorLayer, QgsVectorLayerSimpleLabeling)

SORTIE = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
VERT, ORANGE = "#009E60", "#F38030"

app = QgsApplication([], False)
app.initQgis()
projet = QgsProject.instance()
projet.setCrs(QgsCoordinateReferenceSystem("EPSG:4326"))
projet.setTitle("Foncier rural")


def couche(table, nom, geom=None, type_geom=None, cle="uid"):
    uri = f"service='foncier' key='{cle}' checkPrimaryKeyUnicity='0' "
    if geom:
        uri += f"srid=4326 type={type_geom} "
    uri += f'table="foncier"."{table}"' + (f" ({geom})" if geom else "")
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
limites = couche("ref_limites", "Types de limite", cle="code")
parcelles = couche("parcelles", "1. Parcelles")
sommets = couche("sommets", "2. Sommets", "geom", "Point")
voisins = couche("voisins", "3. Voisins")

# ---------------------------------------------------------------- 1. Parcelle
UID = "uuid('WithoutBraces')"
AGENT = "coalesce(@cloud_username, @user_full_name, 'inconnu')"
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
ACC = "@position_horizontal_accuracy"
choix_parcelle = relation(parcelles, "num_demande")
champ(sommets, "uid", widget="Hidden", defaut=UID)
champ(sommets, "parcelle_uid", "Parcelle", "ValueRelation", choix_parcelle, obligatoire=True, garder=True)
champ(sommets, "num", "Numéro du sommet (sens des aiguilles d'une montre)", "Range",
      {"Min": 1, "Max": 9999, "Step": 1, "AllowNull": False, "Style": "SpinBox"},
      f"coalesce(aggregate('{sommets.id()}', 'max', \"num\", \"parcelle_uid\" = attribute(@parent, 'parcelle_uid')), 0) + 1",
      obligatoire=True)
champ(sommets, "type_sommet", "Y a-t-il une borne ?", "ValueMap", liste(("Oui, borne posée", "BL"), ("Non", "NB")), obligatoire=True)
champ(sommets, "type_leve", "Méthode de levé", "ValueMap", liste(("GNSS", "GNSS"), ("Terrestre", "TERRESTRE"), ("Imagerie", "IMAGERIE")), "'GNSS'", obligatoire=True)
champ(sommets, "precision_cm", "Précision (cm)", "Range", {"Min": 0, "Max": 100000, "Step": 1, "Precision": 0, "AllowNull": True, "Style": "SpinBox"}, f"round({ACC} * 100)")
champ(sommets, "photo", "Photo de la borne", "ExternalResource",
      {"DocumentViewer": 1, "DocumentViewerHeight": 300, "FileWidget": True, "FileWidgetButton": True, "RelativeStorage": 1, "StorageMode": 0},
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
borne = {"Min": 1, "Max": 9999, "Step": 1, "AllowNull": False, "Style": "SpinBox"}
champ(voisins, "sommet_debut", "Du sommet n°", "Range", borne, obligatoire=True)
champ(voisins, "sommet_fin", "Au sommet n°", "Range", borne, obligatoire=True)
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
villages.renderer().setSymbol(QgsFillSymbol.createSimple({"style": "no", "outline_color": ORANGE, "outline_width": "0.8", "outline_style": "dash"}))
base = QgsRuleBasedRenderer.Rule(None)
for nom, filtre, sym in (("Borne", "\"type_sommet\" = 'BL'", {"name": "square", "color": "#ffffff", "outline_color": VERT, "outline_width": "0.8", "size": "4"}),
                         ("Sans borne", "ELSE", {"name": "circle", "color": VERT, "outline_color": "#ffffff", "size": "2.6"})):
    base.appendChild(QgsRuleBasedRenderer.Rule(QgsMarkerSymbol.createSimple(sym), filterExp=filtre, label=nom))
sommets.setRenderer(QgsRuleBasedRenderer(base))
etiq = QgsPalLayerSettings()
etiq.fieldName, etiq.isExpression = "'S' || \"num\"", True
fmt = etiq.format()
fmt.setSize(11)
tampon = fmt.buffer()
tampon.setEnabled(True)
fmt.setBuffer(tampon)
etiq.setFormat(fmt)
sommets.setLabeling(QgsVectorLayerSimpleLabeling(etiq))
sommets.setLabelsEnabled(True)

osm = QgsRasterLayer("type=xyz&url=https://tile.openstreetmap.org/%7Bz%7D/%7Bx%7D/%7By%7D.png&zmax=19&zmin=0&crs=EPSG3857", "OpenStreetMap", "wms")
projet.addMapLayer(osm, False)
projet.layerTreeRoot().insertLayer(-1, osm)
racine = projet.layerTreeRoot()
racine.findLayer(limites.id()).setItemVisibilityChecked(False)
projet.viewSettings().setDefaultViewExtent(QgsReferencedRectangle(QgsRectangle(-8.7, 4.2, -2.4, 10.8), QgsCoordinateReferenceSystem("EPSG:4326")))

chemin = os.path.join(SORTIE, "foncier_rural.qgz")
if not projet.write(chemin):
    sys.exit("Écriture impossible : " + projet.error())
print("Projet créé :", chemin)
