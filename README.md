# Contrôle foncier rural

Appli pour contrôler les levés de parcelles rurales avant de les envoyer à l'AFOR.

Les agents saisissent dans QField, les fiches arrivent dans la base Supabase, la base les contrôle, le chef décide dans l'appli.

Ce n'est pas un outil officiel de l'AFOR. L'appli aide à trouver les erreurs plus tôt ; elle ne remplace ni SCCARTO, ni le SIFOR, ni le géomètre-expert, ni le commissaire-enquêteur.

## Essayer sans rien installer
Ouvre `app/index.html` : tant que `config.js` contient `DEMO: true`, l'appli montre 10 parcelles **fictives**, sans connexion.

## Dossiers
| Dossier | Contenu |
|---|---|
| `app/` | L'appli : `index.html`, `css/`, `js/`, `data/demo.js` |
| `db/schema.sql` | Tables, contrôles, comptes et droits (Supabase / PostGIS) |
| `db/demo.sql` | 10 parcelles fictives, dont 7 avec des erreurs voulues |
| `db/exporter_demo.sql` | Refabrique `app/data/demo.js` à partir de la base |
| `db/retirer_demo.sql` | Enlève les données fictives |
| `qfield/` | Projet QGIS / QField prêt (`foncier_rural.qgz`) et le script qui le fabrique |
| `.github/workflows/` | Installation de la base, mise en ligne, tests |
| `prepa/` | Calcul de la limite proposée et des zones à risque, avec des données ouvertes |
| `tests/` | Tests des contrôles et des droits, sur une base locale |
| `docs/regles_afor.md` | Chaque contrôle et le texte d'où il vient |
| `docs/decisions.md` | Choix faits et ce qui reste à faire |

## Mettre en service
1. **Supabase** : tout est rangé dans le schéma `foncier`. Il peut donc aller dans son propre projet, ou dans un projet qui sert déjà à une autre appli. Dans *Authentication*, désactive les inscriptions libres.
2. **Secrets GitHub** (*Settings > Secrets and variables > Actions*) :

   | Secret | Valeur |
   |---|---|
   | `SUPABASE_DB_URL` | Adresse *Session pooler* de la base, avec son mot de passe |
   | `QFIELD_DB_PASSWORD` | Un nouveau mot de passe d'au moins 16 caractères, réservé à QField |

   L'adresse du projet et sa clé publique (*publishable*) sont dans `.github/workflows/appli.yml`. Ne mets jamais la clé `service_role` ici.

3. **Actions > Installer la base > Run workflow**, puis dans Supabase ajoute `foncier` aux *Exposed schemas* de la *Data API*, sans enlever ceux qui y sont.
4. **Actions > Mise en ligne de l'appli > Run workflow** (après avoir activé *Pages* avec la source *GitHub Actions*).
5. Dans Supabase, crée ton compte en premier : le premier compte devient chef. Crée ensuite ceux des agents.
6. Dans l'appli : le nom d'agent de chacun dans **Réglages**, et les noms des villages dans **Villages**.

## Ordre du travail
1. **La préparation** : dans la fiche du village, le chef indique où il est. Le robot « Préparer les villages » propose une limite, des points à visiter et les villages à inviter. C'est une hypothèse.
2. **Le village** : les agents lèvent les bornes et notent les voisins. Le chef valide la limite.
3. **Les parcelles** : les agents lèvent les champs dans les villages validés. Le chef valide chaque parcelle.

## QField
1. Envoie `qfield/foncier_rural.qgz` sur QFieldCloud. Chaque agent a son propre compte.
2. Dans les *Secrets* du projet QFieldCloud, ajoute un secret *pg_service* nommé `foncier` : hôte et port du *Session pooler*, base `postgres`, utilisateur `qfield_cadastre.<référence du projet>`, mot de passe `QFIELD_DB_PASSWORD`, `sslmode=require`.
3. L'arrêté demande moins d'un mètre sur les bornes. Le GPS d'un téléphone n'y arrive normalement pas : il faut un récepteur GNSS externe relié à QField.

Les photos restent dans QFieldCloud. L'appli dit si une photo existe, elle ne la montre pas encore.

## Tests
Sur une base PostgreSQL + PostGIS locale et vide : `tests/faux_supabase.sql`, `db/schema.sql`, `db/demo.sql`, puis `tests/test_base.sql`.

GitHub les lance à chaque envoi. `tests/test_qfield.py` fait une saisie avec le vrai projet QField (il faut QGIS et un service PostgreSQL `foncier` local).
