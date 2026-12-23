"""Saisit une parcelle avec le vrai projet QField (mêmes valeurs par défaut, même compte limité), puis relit la base.
Base de TEST seulement.   PGSERVICEFILE=... python3 tests/test_qfield.py"""
import os, sys
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
from qgis.core import *
from qgis.PyQt.QtCore import QDate
app = QgsApplication([], False); app.initQgis()
p = QgsProject.instance()
assert p.read(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "qfield", "foncier_rural.qgz"))
C = {c.name(): c for c in p.mapLayers().values()}
assert all(c.isValid() for c in C.values() if c.type() == QgsMapLayerType.VectorLayer)
par, som, voi, vil = C["1. Parcelles"], C["2. Sommets"], C["3. Voisins"], C["Villages"]
print("champs parcelles :", [f.name() for f in par.fields()])

def ajouter(c, valeurs, geom=None):
    attrs = {c.fields().indexOf(k): v for k, v in valeurs.items()}
    ctx = QgsExpressionContext(QgsExpressionContextUtils.globalProjectLayerScopes(c))
    f = QgsVectorLayerUtils.createFeature(c, geom or QgsGeometry(), attrs, ctx)
    for i in range(c.fields().count()):
        ok, err = QgsVectorLayerUtils.validateAttribute(c, f, i, QgsFieldConstraints.ConstraintStrengthHard)
        assert ok, (c.name(), c.fields()[i].name(), err)
    c.startEditing(); assert c.addFeature(f)
    assert c.commitChanges(), c.commitErrors()
    return f

v = next(f for f in vil.getFeatures() if f["nom"] == "Village DEMO")
num = "TEST-" + str(os.getpid())
f = ajouter(par, {"num_demande": num, "village_uid": v["uid"], "demandeur": "Test", "num_piece": "X1", "mode_acces": "HERITAGE",
                  "ota": "Cabinet", "point_rattachement": "CORS"})
uid = f["uid"]
print("uid", uid, "| agent", f["agent"])
# carré dans un coin libre du village, sens des aiguilles d'une montre
for x, y in ((-5.2978, 6.9130), (-5.2972, 6.9130), (-5.2972, 6.9124), (-5.2978, 6.9124)):
    s = ajouter(som, {"parcelle_uid": uid, "type_sommet": "BL", "photo": "DCIM/a.jpg", "precision_cm": 20},
                QgsGeometry.fromPointXY(QgsPointXY(x, y)))
    print("sommet", s["num"], s["leve_le"].toString() if s["leve_le"] else None)
ajouter(voi, {"parcelle_uid": uid, "sommet_debut": 1, "sommet_fin": 3, "nom": "Voisin", "signature": "SIGNEE"})
ajouter(voi, {"parcelle_uid": uid, "sommet_debut": 3, "sommet_fin": 1, "nature": "ROUTE", "nom": "Route"})
# étape 1 : les bornes et un voisin du village
bor, voiv = C["A. Bornes du village"], C["B. Voisins du village"]
autre = next(f for f in vil.getFeatures() if f["nom"] == "Village DEMO 2")
b = ajouter(bor, {"village_uid": autre["uid"], "photo": "DCIM/b.jpg", "precision_cm": 30, "point_rattachement": "CORS"},
            QgsGeometry.fromPointXY(QgsPointXY(-5.2930, 6.8975)))
assert b["num"] == 12 and b["type_sommet"] == "BL", ("numéro de borne", b["num"])
ajouter(voiv, {"village_uid": autre["uid"], "sommet_debut": 10, "sommet_fin": 12, "nom": "Village X", "accord": "ACCORD", "pv_signe": True, "date_pv": QDate(2026, 12, 20)})
bor.startEditing(); assert bor.deleteFeatures([x.id() for x in bor.getFeatures(f"uid = '{b['uid']}'")]); assert bor.commitChanges(), bor.commitErrors()
voiv.startEditing(); assert voiv.deleteFeatures([x.id() for x in voiv.getFeatures("nom = 'Village X'")]); assert voiv.commitChanges(), voiv.commitErrors()
# correction d'une saisie
s = next(som.getFeatures(f"parcelle_uid = '{uid}' and num = 2"))
som.startEditing(); som.changeAttributeValue(s.id(), som.fields().indexOf("precision_cm"), 25); assert som.commitChanges(), som.commitErrors()
g = next(par.getFeatures(f"uid = '{uid}'"))
par.startEditing(); par.changeAttributeValue(g.id(), par.fields().indexOf("remarques"), "corrigé"); assert par.commitChanges(), par.commitErrors()
# interdit : décider
par.startEditing(); par.changeAttributeValue(g.id(), par.fields().indexOf("validation"), "VALIDEE")
assert not par.commitChanges(), "QField peut décider !"; par.rollBack()
print("SAISIE QFIELD OK", num)
