# Décisions (23/12/2026)

- **Foncier rural d'abord**, choisi par Hénoc, en suivant les règles de l'AFOR.
- **Appli séparée** de l'appli eau : autre dépôt, et un schéma `foncier` à part dans la base. Supabase gratuit limite à 2 projets actifs, donc les deux applis peuvent partager un projet.
- **La limite est calculée à partir des sommets**, pas dessinée. Écarté : un polygone dessiné à part, car il peut ne pas correspondre aux points.
- **Les contrôles sont en SQL, dans la base.** L'appli les affiche seulement. La démo montre les vrais résultats de ces contrôles.
- **Le chef peut valider malgré une erreur, mais avec un commentaire.** Chaque décision est notée dans un journal.
- **Un changement après la décision remet la parcelle « à contrôler ».**

- **Couleurs du site afor.ci** (blanc, vert #009E60, orange #F38030), sans son logo : l'appli n'est pas officielle.
- **QField écrit directement dans la base.** Écarté : un robot d'import, trop lent sur l'appli eau.
- **Équipe et villages se règlent dans l'appli**, sans SQL.
- **La limite du village se lève sur le terrain, avant les parcelles.** Hénoc : il n'existe pas de limites prêtes. Le chef peut quand même charger une limite officielle depuis un fichier.
- **Une parcelle dans un village non validé est signalée**, mais pas bloquée.

- **La limite préparée par satellite est une hypothèse.** Chaque point du terrain revient au village qui l'atteint au moindre effort : traverser une rivière, un marais ou une pente coûte plus cher. Les coûts sont notre choix (`prepa/calcul.py`, `COUT`), pas une règle. Elle ne connaît ni l'histoire ni les accords. Elle n'est jamais copiée dans la limite du village. Une limite voisine déjà validée est respectée.
- **Une carte ouverte ne bloque jamais.** Elle donne un point « à vérifier » : elle peut être décalée de plusieurs mètres et incomplète. Seules une forêt classée ou une aire protégée chargées par le chef bloquent une parcelle. Un permis minier est seulement signalé.
- **L'eau vient des rivières et plans d'eau de la carte.** Elle est mesurée depuis le tracé, pas depuis la ligne des plus hautes eaux que demande l'annexe 3 : à mesurer sur place. Les petits ruisseaux ne sont pas contrôlés.
- **Le calcul tourne dans GitHub Actions**, gratuit. Écarté : un serveur à payer. Les journaux y sont publics, donc sans nom de village ni position.

Sources ouvertes : Overture Maps 2026-12-16 (dont OpenStreetMap, licence ODbL), relief Copernicus DEM 30 m, occupation du sol ESA WorldCover 2021.

## Sécurité
Testé sur une base locale : un agent ne voit que ses parcelles, ne valide pas, ne change ni son rôle ni les règles ; un compte non relié ou désactivé ne voit rien ; un visiteur non connecté non plus ; QField ne peut ni décider ni supprimer une parcelle ; il reste toujours un chef actif. L'appli connectée a été essayée avec un compte chef et un compte agent, à travers PostgREST (le moteur d'API de Supabase) et une connexion simulée.
Pas encore testé : le vrai projet Supabase, le vrai QFieldCloud, un vrai téléphone.
Essayé avec la base de l'appli eau (copie locale) : sa structure ne change pas, ses tests passent toujours, et le compte QField du foncier ne lit pas ses tables.
Pas couvert : tous les téléphones partagent le compte `qfield_cadastre` ; pas de sauvegarde automatique.
Les noms, pièces d'identité et litiges sont des données personnelles : vérifier les obligations auprès de l'ARTCI avant de saisir de vraies personnes.

## Reste à faire
1. Photos visibles dans l'appli.
2. Export des trois fichiers shape (polygone, points, lignes) pour SCCARTO. Il demande la projection TMCI-5.5 : **ses paramètres officiels n'ont pas été trouvés**, il faut les demander (AFOR ou BNETD/CIGN). En attendant, tout est stocké en longitude / latitude WGS 84, et les superficies sont calculées sur l'ellipsoïde, donc elles peuvent différer un peu de celles du plan officiel.
3. Couches officielles à obtenir puis à charger dans Réglages : forêts classées (SODEFOR), parcs (OIPR), permis miniers (cadastre minier). Aucune n'a été trouvée en accès libre.
4. Empiètement sur titres fonciers et certificats existants : il faut ces couches.
5. Suivi de la publicité de 30 jours et des oppositions.
