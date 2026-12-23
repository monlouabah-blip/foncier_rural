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

## Sécurité
Testé sur une base locale : un agent ne voit que ses parcelles, ne valide pas, ne change ni son rôle ni les règles ; un compte non relié ou désactivé ne voit rien ; un visiteur non connecté non plus ; QField ne peut ni décider ni supprimer une parcelle ; il reste toujours un chef actif. L'appli connectée a été essayée avec un compte chef et un compte agent, à travers PostgREST (le moteur d'API de Supabase) et une connexion simulée.
Pas encore testé : le vrai projet Supabase, le vrai QFieldCloud, un vrai téléphone.
Essayé avec la base de l'appli eau (copie locale) : sa structure ne change pas, ses tests passent toujours, et le compte QField du foncier ne lit pas ses tables.
Pas couvert : tous les téléphones partagent le compte `qfield_cadastre` ; pas de sauvegarde automatique.
Les noms, pièces d'identité et litiges sont des données personnelles : vérifier les obligations auprès de l'ARTCI avant de saisir de vraies personnes.

## Reste à faire
1. Photos visibles dans l'appli.
2. Export des trois fichiers shape (polygone, points, lignes) pour SCCARTO. Il demande la projection TMCI-5.5 : **ses paramètres officiels n'ont pas été trouvés**, il faut les demander (AFOR ou BNETD/CIGN). En attendant, tout est stocké en longitude / latitude WGS 84, et les superficies sont calculées sur l'ellipsoïde, donc elles peuvent différer un peu de celles du plan officiel.
3. Emprises du domaine public : 12,5 m de part et d'autre de l'axe des routes, 25 m le long des eaux navigables, lagunes, lacs et étangs (annexe 3).
4. Empiètement sur titres fonciers, certificats existants et forêts classées : il faut ces couches.
5. Suivi de la publicité de 30 jours et des oppositions.
