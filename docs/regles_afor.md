# Les contrôles et leur source

Sources
- **Arrêté** interministériel n°0779 du 30 octobre 2025, mesures d'une parcelle du domaine foncier rural : https://www.afor.ci/storage/order/695410ecdf7f2_Arr%C3%AAt%C3%A9%20Interminist%C3%A9riel%20n%C2%B00779%20du%2030%20octobre%202025.pdf
- **MOI 3.1** de l'AFOR (mars 2025), avec le catalogue des motifs de rejet (annexe 4) et les contrôles SCCARTO : https://lexterra.ci/data/textes_autres/organismes/AFOR/MOI-3.1_Edition-consolid%C3%A9e-compl%C3%A8te_Version-finale-v%C3%A9rifi%C3%A9e.pdf
- **Annexe 3**, normes techniques de délimitation : https://www.observaterra.ci/images/Toolbox/MOI_v31/Annexe%203_Normes-cartographiques_280325_clean.pdf
- **Procédure** du certificat foncier : https://www.afor.ci/procedures/certificat-foncier

| Contrôle | Règle | Source |
|---|---|---|
| Limite fermée et valide | Pas de géométrie invalide | SCCARTO C22 |
| Points = sommets de la parcelle | La base trace la limite à partir des sommets, donc toujours respecté | SCCARTO C12, C13, C23, C24 |
| Sommets partagés entre voisines | Mêmes sommets pour deux parcelles contiguës | SCCARTO C14, C25 |
| Pas de sommet en double | | SCCARTO C19 |
| Parcelle dans le village | | SCCARTO C26 |
| Pas de chevauchement | Au-delà de 1 m² | SCCARTO C29 |
| Numérotation des sommets | Sens des aiguilles d'une montre | Annexe 3 |
| Nombre de bornes | Un dixième des points, minimum 4 | Arrêté art. 4 |
| Borne à chaque changement de voisin | | Arrêté art. 5 |
| Précision des bornes | 0 à 99 cm | Arrêté art. 4 |
| Précision des autres sommets | 0 à 200 cm | Arrêté art. 4 |
| Signature des voisins | Signature, ou formulaire de carence | Catalogue 4a |
| Limites refusées | Piste, voie ferrée, ligne électrique, ruisseau non permanent, village, terre communautaire sans nom, bas-fond, plantation | Catalogue 4a |
| Pièce d'identité | Numéro présent | Catalogue 2a |
| Cession | Après le 14/10/2019 : certificat foncier de la parcelle cédée obligatoire | Catalogue 3c |
| Litige | Signalé au chef | Catalogue 3d |

**Contrôles internes, qui ne viennent PAS de l'AFOR** (réglables dans `regles_controle`) : agent à moins de 20 m du sommet, photo de chaque borne, vitesse de levé de 8 km/h au plus, écart de superficie de 5 % au plus. Le seuil de 1 m² pour le chevauchement et celui de 10 m pour dire que deux parcelles sont mitoyennes sont aussi des choix de l'appli.

**À faire valider par un géomètre-expert agréé ou l'AFOR** avant tout usage réel.
