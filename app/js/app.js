/* Contrôle des levés de parcelles rurales : liste, carte, agents, fiche et décision. */
(() => {
  'use strict';
  const cfg = window.CONFIG || {};
  const source = creerSource(cfg);
  const $ = s => document.querySelector(s);
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const fz = { timeZone: 'Africa/Abidjan' };
  const jour = d => d ? new Date(d).toLocaleDateString('fr-FR', fz) : 'non renseignée';
  const heure = d => new Date(d).toLocaleString('fr-FR', { ...fz, dateStyle: 'short', timeStyle: 'short' });
  const nb = (x, d = 2) => x == null ? '–' : Number(x).toLocaleString('fr-FR', { minimumFractionDigits: d, maximumFractionDigits: d });
  const pluriel = (n, mot) => `${n} ${mot}${n > 1 ? 's' : ''}`;

  const ETAT = { OK: 'Sans erreur', A_VERIFIER: 'À vérifier', A_CORRIGER: 'À corriger', A_LEVER: 'À lever' };
  const REMPLI = { OK: '#009e60', A_VERIFIER: '#f38030', A_CORRIGER: '#b2182b' };
  const DECISION = { VALIDEE: 'Validée par le chef', REJETEE: 'Rejetée par le chef', A_CONTROLER: 'Pas encore de décision' };
  const DECISION_VILLAGE = { VALIDEE: 'Limite validée par le chef', REJETEE: 'Limite rejetée par le chef', A_CONTROLER: 'Pas encore de décision' };
  const FAMILLES = {
    Limites: 'Pas de chevauchement, bien raccordée, dans le village',
    Conflits: "Rien trouvé sur les cartes : eau, routes, forêts classées, permis miniers",
    Bornes: 'Assez de bornes, bien placées, assez précises',
    Voisins: 'Tour complet, noms et signatures présents',
    Dossier: 'Pièces et dates présentes',
    Agent: 'Agent sur place, photos présentes, durée normale',
  };
  const FAMILLES_VILLAGE = {
    Limites: "Limite fermée, sans empiéter sur un autre village",
    Conflits: "Rien trouvé sur les cartes : forêts classées, aires protégées, permis miniers, autres villages",
    Bornes: 'Bornes assez proches et assez précises',
    Voisins: 'Tour complet, voisins d\'accord et PV signés',
    Agent: 'Agent sur place, photos présentes',
  };
  const NATURE = { VILLAGE: 'Village', DOMAINE_PUBLIC: 'Domaine public', COURSDEAU: 'Cours d\'eau', FORET: 'Forêt' };
  const e = { moi: null, villages: [], parcelles: [], carte: null, couche: null, plan: null, ouverte: null };

  // ------------------------------------------------------------ démarrage
  async function demarrer() {
    e.moi = await source.session();
    $('#connexion').hidden = !!e.moi; $('#appli').hidden = !e.moi;
    if (!e.moi) return;
    $('#qui').textContent = source.demo ? 'Version de démonstration, avec des données fictives'
      : `${e.moi.nom}, ${e.moi.role === 'chef' ? "chef d'équipe" : 'agent'}`;
    $('#quitter').hidden = $('#export').hidden = !!source.demo;
    $('#t-reglages').hidden = source.demo || e.moi.role !== 'chef';
    await charger();
    if (!e.parcelles.length) $('#t-villages').click();   // au début du projet, on commence par les villages
    if (e.moi.lie === false) dire("Ton compte n'est pas encore relié à ton nom d'agent. Demande au chef de le faire.");
  }
  function dire(t) { $('#message').textContent = t || ''; $('#message').hidden = !t; }

  async function charger() {
    try { Object.assign(e, await source.tout()); dire(''); }
    catch { dire('Impossible de charger les données. Vérifie ta connexion.'); return; }
    rendre();
  }

  $('#form-connexion').addEventListener('submit', async ev => {
    ev.preventDefault(); $('#erreur-connexion').textContent = '';
    try { await source.connecter($('#email').value.trim(), $('#mdp').value); $('#mdp').value = ''; await demarrer(); }
    catch { $('#erreur-connexion').textContent = 'E-mail ou mot de passe incorrect.'; }
  });
  $('#quitter').addEventListener('click', async () => { await source.quitter(); location.reload(); });

  function rendre() {
    const ps = e.parcelles, c = k => ps.filter(p => p.controle === k).length;
    $('#chiffres').innerHTML = [['Parcelles', ps.length], ['À corriger', c('A_CORRIGER')], ['À vérifier', c('A_VERIFIER')],
      ['Validées', ps.filter(p => p.validation === 'VALIDEE').length]].map(([t, n]) => `<div><dt>${t}</dt><dd>${n}</dd></div>`).join('');
    const v = e.villages[0];
    $('#pied').textContent = (e.villages.length === 1 ? `${v.nom}, ${v.sous_prefecture}. ` : '') +
      "Contrôles tirés des textes de l'AFOR. Cette appli n'est pas un outil officiel de l'AFOR.";
    rendreListe(); rendreVillages(); rendreAgents(); if (e.carte) rendreCarte();
  }

  // ------------------------------------------------------------ liste
  // Petit croquis de la parcelle, nord en haut
  function croquis(p) {
    const pts = p.geojson?.type === 'MultiPolygon' ? p.geojson.coordinates[0]?.[0] : p.geojson?.coordinates?.[0];
    if (!pts) return '<svg class="croquis" viewBox="0 0 84 84" aria-hidden="true"></svg>';
    const k = Math.cos(pts[0][1] * Math.PI / 180), xs = pts.map(q => q[0] * k), ys = pts.map(q => -q[1]);
    const x0 = Math.min(...xs), y0 = Math.min(...ys), l = Math.max(...xs) - x0, h = Math.max(...ys) - y0, z = 72 / Math.max(l, h);
    const xy = pts.map((_, i) => [6 + (xs[i] - x0) * z + (72 - l * z) / 2, 6 + (ys[i] - y0) * z + (72 - h * z) / 2].map(n => n.toFixed(1)));
    return `<svg class="croquis" viewBox="0 0 84 84" aria-hidden="true"><polygon points="${xy.map(q => q.join()).join(' ')}"/>${
      (p.geojson.type === 'MultiPolygon' ? [] : xy.slice(1)).map(q => `<circle cx="${q[0]}" cy="${q[1]}" r="2.6"/>`).join('')}</svg>`;
  }
  const badge = p => `<span class="etat ${esc(p.controle)}">${ETAT[p.controle]}</span>`;

  function rendreListe() {
    const f = $('#filtre').value, q = $('#recherche').value.trim().toLowerCase();
    const vus = e.parcelles.filter(p => (f === 'tout' || p.controle === f || p.validation === f || f === 'attente' && p.validation === 'A_CONTROLER')
      && (!q || [p.num_demande, p.demandeur, p.agent].join(' ').toLowerCase().includes(q)));
    $('#liste').innerHTML = vus.map(p => `<li><button data-uid="${esc(p.uid)}">${croquis(p)}<span>
        <span class="ligne1"><span class="num">${esc(p.num_demande)}</span>${badge(p)}</span>
        <span class="doux">${esc(p.demandeur)}, ${nb(p.superficie_ha)} ha, levée par ${esc(p.agent)}</span>
        ${p.motifs.slice(0, 2).map(m => `<span class="motif">${esc(m.texte)}</span>`).join('')}
        ${p.motifs.length > 2 ? `<span class="motif doux">et ${pluriel(p.motifs.length - 2, 'autre')}</span>` : ''}
        ${p.validation !== 'A_CONTROLER' ? `<span class="decision">${DECISION[p.validation]}</span>` : ''}
      </span></button></li>`).join('') || `<li class="vide">${e.parcelles.length ? 'Aucune parcelle ici.' : 'Aucune parcelle pour le moment. Elles arrivent ici dès que les agents synchronisent QField.'}</li>`;
  }
  $('#filtre').addEventListener('change', rendreListe);
  $('#recherche').addEventListener('input', rendreListe);
  $('#liste').addEventListener('click', ev => { const b = ev.target.closest('[data-uid]'); if (b) ouvrir(b.dataset.uid); });

  // ------------------------------------------------------------ villages
  function rendreVillages() {
    $('#villages').innerHTML = e.villages.map(v => `<li><button data-uid="${esc(v.uid)}">${croquis(v)}<span>
        <span class="ligne1"><span class="num">${esc(v.nom)}</span>${badge(v)}</span>
        <span class="doux">${esc(v.sous_prefecture)}${v.superficie_ha == null ? '' : `, ${nb(v.superficie_ha, 0)} ha`}${v.nb_bornes ? `, ${pluriel(v.nb_bornes, 'borne')}` : ''}</span>
        ${v.controle === 'A_LEVER' ? '<span class="motif">Aucune borne pour le moment</span>' : ''}
        ${v.motifs.slice(0, 2).map(m => `<span class="motif">${esc(m.texte)}</span>`).join('')}
        ${v.motifs.length > 2 ? `<span class="motif doux">et ${pluriel(v.motifs.length - 2, 'autre')}</span>` : ''}
        ${v.validation !== 'A_CONTROLER' ? `<span class="decision">${DECISION_VILLAGE[v.validation]}</span>` : ''}
      </span></button></li>`).join('') || `<li class="vide">Aucun village. ${e.moi.role === 'chef' ? 'Ajoute le premier ci-dessous.' : 'Le chef doit en ajouter un.'}</li>`;
    $('#form-village').hidden = source.demo || e.moi.role !== 'chef';
  }
  $('#villages').addEventListener('click', ev => { const b = ev.target.closest('[data-uid]'); if (b) ouvrir(b.dataset.uid); });

  // ------------------------------------------------------------ agents
  function rendreAgents() {
    const par = Map.groupBy ? Map.groupBy(e.parcelles, p => p.agent) : e.parcelles.reduce((m, p) => m.set(p.agent, [...(m.get(p.agent) || []), p]), new Map());
    $('#agents').innerHTML = [...par].map(([nom, ps]) => ({ nom, ps, ok: ps.filter(p => p.controle === 'OK').length }))
      .sort((a, b) => a.ok / a.ps.length - b.ok / b.ps.length).map(({ nom, ps, ok }) => {
        const ha = ps.reduce((s, p) => s + Number(p.superficie_ha || 0), 0);
        return `<li><div class="ligne1"><span class="num">${esc(nom)}</span><span class="doux">${pluriel(ps.length, 'parcelle')}, ${nb(ha, 1)} ha</span></div>
          <div class="barre" aria-hidden="true">${['OK', 'A_VERIFIER', 'A_CORRIGER'].map(k => `<span class="b-${k}" style="width:${100 * ps.filter(p => p.controle === k).length / ps.length}%"></span>`).join('')}</div>
          <p class="doux">${ok} sans erreur sur ${ps.length}. Dernier levé : ${jour(ps.map(p => p.leve_le).filter(Boolean).sort().at(-1))}</p></li>`;
      }).join('') || '<li class="vide">Aucun agent.</li>';
  }

  // ------------------------------------------------------------ onglets et carte
  document.querySelectorAll('[role=tab]').forEach(b => b.addEventListener('click', () => {
    document.querySelectorAll('[role=tab]').forEach(x => x.setAttribute('aria-selected', x === b));
    for (const v of ['villages', 'liste', 'carte', 'agents', 'reglages']) $('#v-' + v).hidden = v !== b.dataset.vue;
    if (b.dataset.vue === 'carte') { if (!e.carte) creerCarte(); e.carte.invalidateSize(); rendreCarte(); }
    if (b.dataset.vue === 'reglages') rendreReglages();
  }));
  // Pas de fond de carte en démo : le village est inventé
  const fond = c => { if (!source.demo) L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 19, attribution: '© OpenStreetMap' }).addTo(c); };
  function creerCarte() {
    e.carte = L.map('carte', { attributionControl: !source.demo, zoomSnap: .25 });
    fond(e.carte); L.control.scale({ imperial: false }).addTo(e.carte);
    e.couche = L.layerGroup().addTo(e.carte);
  }
  function rendreCarte() {
    e.couche.clearLayers();
    const bornes = L.latLngBounds([]);
    for (const v of e.villages) if (v.geojson) bornes.extend(L.geoJSON(v.geojson, { interactive: false, style: { color: v.validation === 'VALIDEE' ? '#333' : '#f38030', weight: 3, dashArray: '10 7', fill: false } }).addTo(e.couche).getBounds());
    for (const p of e.parcelles) {
      if (!p.geojson) continue;
      const g = L.geoJSON(p.geojson, { style: { color: '#000', weight: 1.5, fillColor: REMPLI[p.controle], fillOpacity: .72 } }).addTo(e.couche);
      g.bindTooltip(esc(p.num_demande.replace(/^.*-/, '')), { permanent: true, direction: 'center', className: 'etiq' }).on('click', () => ouvrir(p.uid));
      bornes.extend(g.getBounds());
    }
    if (e.cadree) return;
    if (bornes.isValid()) { e.carte.fitBounds(bornes, { padding: [14, 14] }); e.cadree = true; } else e.carte.setView([7.54, -5.55], 6);
  }

  // ------------------------------------------------------------ fiche
  const fiche = $('#fiche');
  $('#fermer').addEventListener('click', () => fiche.close());
  fiche.addEventListener('close', () => { e.plan?.remove(); e.prepa?.remove(); e.plan = e.prepa = null; e.ouverte = null; });

  async function ouvrir(uid) {
    const village = e.villages.some(x => x.uid === uid);
    const p = (village ? e.villages : e.parcelles).find(x => x.uid === uid); if (!p) return;
    e.ouverte = uid;
    $('#fiche-titre').textContent = village ? p.nom : p.num_demande;
    $('#fiche-corps').innerHTML = '<p>Chargement…</p>';
    if (!fiche.open) fiche.showModal();
    let d;
    try { d = await source.detail(uid, village, p.village_uid); } catch { $('#fiche-corps').innerHTML = '<p>Impossible de charger la fiche. Vérifie ta connexion.</p>'; return; }
    if (e.ouverte !== uid) return;   // une autre fiche a été ouverte entre-temps
    e.plan?.remove(); e.prepa?.remove(); e.plan = e.prepa = null;
    const decision = village ? DECISION_VILLAGE : DECISION, lettre = village ? 'B' : 'S';
    const infos = village ? [['Superficie', p.superficie_ha == null ? 'inconnue' : nb(p.superficie_ha, 1) + ' ha'], ['Périmètre', p.perimetre_m == null ? 'inconnu' : nb(p.perimetre_m / 1000, 1) + ' km'],
      ['Bornes', p.nb_bornes], ['Levée par', p.agents || 'personne'], ['Sous-préfecture', p.sous_prefecture], ['Département', p.departement], ['Région', p.region],
      ['Origine de la limite', { LEVE: 'Levée sur le terrain', FICHIER: 'Fichier chargé par le chef' }[p.limite_source] || 'pas encore levée']]
    : [['Demandeur', p.demandeur], ["Pièce d'identité", p.num_piece || 'manquante'], ['Superficie mesurée', nb(p.superficie_ha, 4) + ' ha'],
      ['Superficie déclarée', p.superficie_declaree_ha == null ? 'non renseignée' : nb(p.superficie_declaree_ha, 1) + ' ha'], ['Périmètre', nb(p.perimetre_m, 0) + ' m'],
      ['Type de certificat', p.type_cf === 'COLLECTIF' ? 'Collectif' : 'Individuel'],
      ["Mode d'accès", { HERITAGE: 'Héritage', ACHAT: 'Achat', DON: 'Don', AUTRE: 'Autre' }[p.mode_acces] + (p.date_cession ? ', le ' + jour(p.date_cession) : '')],
      ['PV des limites', jour(p.date_constat)], ['Levée par', p.agent], ['Village', p.village]];
    $('#fiche-corps').innerHTML = `
      <div class="ligne1"><span class="doux">${village ? esc(p.sous_prefecture) : `${esc(p.demandeur)}, ${nb(p.superficie_ha)} ha`}</span>${badge(p)}</div>
      ${p.geojson ? `<div id="plan" role="img" aria-label="Plan avec les bornes et les voisins"></div><p class="doux">Rond : borne. ${village ? '' : 'Petit point : sommet sans borne. '}Croix rouge : agent à plus de 20 m du point.${legendeZones(d.zones)}</p>` : ''}
      ${village && p.controle === 'A_LEVER' ? prepaHtml(d.prepa) : ''}
      <h3>Contrôles</h3>
      ${p.controle === 'A_LEVER' ? '<p>Les agents n\'ont encore envoyé aucune borne. La limite se dessinera toute seule à partir de la troisième.</p>' : Object.entries(village ? FAMILLES_VILLAGE : FAMILLES).map(([f, bien]) => {
        const ms = p.motifs.filter(m => m.famille === f);
        const cl = !ms.length ? 'bon' : ms.some(m => m.bloquant) ? 'rouge' : 'orange';
        return `<div class="famille"><b class="${cl}" aria-hidden="true">${{ bon: '✓', rouge: '✕', orange: '!' }[cl]}</b><div><b>${f}</b>${
          ms.map(m => `<p class="${m.bloquant ? 'rouge' : 'orange'}">${esc(m.texte)}<br><small>${esc(m.source)}</small></p>`).join('') || `<p class="doux">${bien}</p>`}</div></div>`;
      }).join('')}
      ${p.motifs.length ? '<button id="copier" class="btn">Copier le message pour l\'agent</button>' : ''}
      ${village && p.controle !== 'A_LEVER' ? prepaHtml(d.prepa) : ''}
      ${p.controle === 'A_LEVER' ? '' : e.moi.role === 'chef' ? `<div class="bloc"><h3>Ta décision</h3>
        <p>${decision[p.validation]}${p.valide_le ? `, le ${heure(p.valide_le)} par ${esc(p.valide_par)}` : ''}</p>
        <label for="commentaire">Commentaire</label><textarea id="commentaire" rows="2">${esc(p.commentaire_chef)}</textarea>
        <div class="boutons"><button class="btn rejeter" data-d="REJETEE">Rejeter</button><button class="btn valider" data-d="VALIDEE">Valider</button></div>
        <p id="erreur-decision" class="erreur" role="alert"></p></div>`
      : `<div class="bloc"><h3>Décision du chef</h3><p>${decision[p.validation]}</p>${p.commentaire_chef ? `<p>${esc(p.commentaire_chef)}</p>` : ''}</div>`}
      ${d.voisins.length ? `<h3>Voisins</h3>
      <table><thead><tr><th>Limite</th><th>Voisin</th><th>${village ? 'Accord et PV' : 'Signature'}</th></tr></thead><tbody>${d.voisins.map(v => `<tr><td>${lettre}${v.sommet_debut} à ${lettre}${v.sommet_fin}</td>
        <td>${esc(v.nom || 'sans nom')}<br><span class="doux">${esc(village ? NATURE[v.nature] : v.libelle)}</span></td>
        <td>${village ? accordVillage(v) : !v.signature_requise ? 'Pas demandée' : { SIGNEE: 'Signé', CARENCE: 'Carence', ABSENTE: '<b class="rouge">Absente</b>' }[v.signature]}</td></tr>`).join('')}</tbody></table>` : ''}
      ${d.sommets.length ? `<h3>${village ? 'Bornes' : 'Sommets'}</h3>
      <table><thead><tr><th>N°</th><th>Type</th><th>Précision</th><th>Photo</th></tr></thead><tbody>${d.sommets.map(s => `<tr><td>${lettre}${s.num}</td>
        <td>${{ BL: 'Borne', NB: 'Sans borne', BT1: 'Témoin', BT2: 'Témoins (2)' }[s.type_sommet]}</td><td>${s.precision_cm == null ? '–' : nb(s.precision_cm, 0) + ' cm'}</td><td>${s.photo_presente ? 'Oui' : 'Non'}</td></tr>`).join('')}</tbody></table>` : ''}
      <h3>${village ? 'Le village' : 'Dossier'}</h3><dl class="infos">${infos.map(([t, x]) => `<div><dt>${t}</dt><dd>${esc(x)}</dd></div>`).join('')}</dl>`;
    fiche.scrollTop = 0;
    if (p.geojson) dessinerPlan(p, d, village);
    if (village) brancherPrepa(p, d);
    $('#copier')?.addEventListener('click', () => copier(p, village));
    fiche.querySelectorAll('[data-d]').forEach(b => b.addEventListener('click', () => decider(p, b.dataset.d, village)));
  }

  const accordVillage = v => (['VILLAGE', 'DOMAINE_PUBLIC'].includes(v.nature) ? { ACCORD: "D'accord", DESACCORD: '<b class="rouge">Désaccord</b>', ABSENT: '<b class="rouge">Pas venu</b>' }[v.accord] + '<br>' : '')
    + (v.pv_signe ? 'PV signé' : '<b class="rouge">PV non signé</b>');

  // Plan façon AFOR : parcelle grise, trait noir, sommets blancs numérotés, voisins en italique
  function dessinerPlan(p, d, village) {
    const c = e.plan = L.map('plan', { zoomControl: false, attributionControl: false, scrollWheelZoom: false, zoomSnap: .25 });
    fond(c); zonesSur(c, d.zones);
    for (const a of e.parcelles) if (a.uid !== p.uid && a.geojson) L.geoJSON(a.geojson, { interactive: false, style: { color: '#777', weight: 1, fill: false } }).addTo(c);
    for (const v of e.villages) if (v.uid !== p.uid && v.geojson) L.geoJSON(v.geojson, { interactive: false, style: { color: '#000', weight: 2, dashArray: '8 6', fill: false } }).addTo(c);
    const g = L.geoJSON(p.geojson, { interactive: false, style: { color: '#000', weight: 2, fillColor: '#262626', fillOpacity: .15 } }).addTo(c);
    c.fitBounds(g.getBounds(), { padding: [108, 44] });
    for (const a of e.parcelles) if (a.uid !== p.uid && a.geojson && p.geojson) {   // zones de chevauchement signalées
      if (p.motifs.some(m => m.texte.startsWith(`Chevauche la parcelle ${a.num_demande} `))) L.geoJSON(a.geojson, { interactive: false, style: { color: '#b2182b', weight: 2, fillColor: '#b2182b', fillOpacity: .25 } }).addTo(c);
    }
    const centre = g.getBounds().getCenter(), par = Object.fromEntries(d.sommets.map(s => [s.num, s]));
    const pousse = (lat, lon, m) => { const a = c.latLngToContainerPoint([lat, lon]), b = c.latLngToContainerPoint(centre), v = a.subtract(b), l = Math.hypot(v.x, v.y) || 1; return c.containerPointToLatLng(a.add(v.multiplyBy(m / l))); };
    const texte = (ll, t, cl, dir = 'center') => L.tooltip({ permanent: true, direction: dir, offset: [0, 0], className: 'etiq ' + cl, interactive: false }).setLatLng(ll).setContent(esc(t)).addTo(c);
    for (const s of d.sommets) {
      if (s.gps_lat != null && c.distance([s.lat, s.lon], [s.gps_lat, s.gps_lon]) > 20) L.marker([s.gps_lat, s.gps_lon], { interactive: false, icon: L.divIcon({ className: '', html: '<svg width="10" height="10" style="display:block"><path d="M1 1l8 8M9 1l-8 8" stroke="#b2182b" stroke-width="2"/></svg>', iconSize: [10, 10] }) }).addTo(c);
      L.circleMarker([s.lat, s.lon], { interactive: false, radius: s.type_sommet !== 'NB' ? (village ? 5 : 6) : 2.5, color: '#000', weight: 1.5, fillColor: s.type_sommet !== 'NB' ? '#fff' : '#000', fillOpacity: 1 }).addTo(c);
      if (s.type_sommet !== 'NB') texte(pousse(s.lat, s.lon, 15), (village ? 'B' : 'S') + s.num, '');
    }
    const n = d.sommets.length;
    for (const v of d.voisins) {   // nom au milieu du tronçon
      const nbre = ((v.sommet_fin - v.sommet_debut + n) % n) || n, m = v.sommet_debut + nbre / 2;
      const a = par[(Math.floor(m) - 1) % n + 1], b = par[(Math.ceil(m) - 1) % n + 1];
      if (!a || !b) continue;
      const lat = (a.lat + b.lat) / 2, lon = (a.lon + b.lon) / 2;
      const q = c.latLngToContainerPoint([lat, lon]).subtract(c.latLngToContainerPoint(centre));
      const cote = Math.abs(q.x) > Math.abs(q.y);   // à gauche ou à droite : le nom part vers l'extérieur
      texte(pousse(lat, lon, (cote ? 6 : 24) + (village ? 16 : 0)), v.nom || 'sans nom', 'voisin', cote ? (q.x < 0 ? 'left' : 'right') : 'center');
    }
  }

  // ------------------------------------------------------------ préparation par satellite
  const ZONE = { EAU: ['Eau', '#2166ac'], MER: ['Mer', '#2166ac'], ROUTE: ['Route', '#666'], FORET: ['Forêt classée', '#1b7837'], PROTEGE: ['Aire protégée', '#1b7837'], MINE: ['Permis minier', '#762a83'] };
  const zonesSur = (c, zones) => { for (const z of zones || []) L.geoJSON(z.geojson, { interactive: false, style: { color: ZONE[z.type][1], weight: z.type === 'ROUTE' ? 1.5 : 2.5, fillOpacity: .18 } }).addTo(c); };
  const legendeZones = zones => [...new Set((zones || []).map(z => ZONE[z.type][0]))].map(t => ` <span class="cle"><i style="background:${Object.values(ZONE).find(z => z[0] === t)[1]}"></i>${t}</span>`).join('');
  const LANCER = 'https://github.com/monlouabah-blip/foncier_rural/actions/workflows/preparer.yml';

  function prepaHtml(a) {
    const chef = e.moi.role === 'chef' && !source.demo;
    if (!a && !chef) return '';
    const choix = chef ? `<details class="choix"${a ? '' : ' open'}><summary>${a ? 'Changer la position et recalculer' : 'Où est le village ?'}</summary>
        <label for="p-nom">Cherche son nom, ou touche la carte</label><input id="p-nom" type="search" autocomplete="off" placeholder="Nom du village">
        <ul id="p-trouves"></ul><div id="p-carte"></div>
        <button id="p-demander" class="btn plein" disabled>Préparer ce village</button><p id="p-erreur" class="erreur" role="alert"></p></details>` : '';
    if (!a) return `<div class="bloc"><h3>Préparer avant le terrain</h3><p>L'appli peut proposer une première limite, à partir du relief, des rivières et des villages autour.</p>${choix}</div>`;
    const r = a.resume;
    return `<div class="bloc"><h3>Préparation par satellite</h3>
      ${a.etat === 'DEMANDEE' ? `<p>Calcul demandé le ${heure(a.demande_le)}. Il part tout seul, mais parfois tard.</p>${chef ? `<p>Pour aller plus vite, ouvre cette page puis touche « Run workflow » : <a href="${LANCER}" target="_blank" rel="noopener">lancer le calcul</a></p>` : ''}` : ''}
      ${a.etat === 'ERREUR' ? '<p class="rouge">Le calcul a échoué. Demande-le encore une fois.</p>' : ''}
      ${a.geojson ? `<p><b>Hypothèse, pas la vraie limite.</b> Seuls les villages peuvent la confirmer.</p>
      <div id="plan-prepa" role="img" aria-label="Limite proposée et points à visiter"></div>
      <p class="doux">Pointillé orange : limite proposée. Numéro : point à visiter.${legendeZones(a.zones)}</p>
      <dl class="infos"><div><dt>Superficie proposée</dt><dd>${nb(a.superficie_ha, 0)} ha</dd></div><div><dt>Tour</dt><dd>${nb(a.perimetre_m / 1000, 1)} km</dd></div>
        <div><dt>Limite le long de l'eau</dt><dd>${nb(r.part_eau, 0)} %</dd></div><div><dt>Occupation du sol</dt><dd>${Object.entries(r.occupation).sort((x, y) => y[1] - x[1]).slice(0, 4).map(([k, v]) => `${esc(k)} ${nb(v, 0)} %`).join(', ')}</dd></div></dl>
      <h3>Villages à inviter</h3><p>${r.voisins.map(v => `${esc(v.nom)} (${nb(v.longueur_m / 1000, 1)} km)`).join(', ') || 'Aucun village connu autour.'}</p>
      ${r.bord_lointain_m ? `<p class="doux">Sur ${nb(r.bord_lointain_m / 1000, 1)} km, aucun village connu à moins de 8 km : demande sur place.</p>` : ''}
      <details><summary>Points à visiter (${a.points.length})</summary><ol class="points">${a.points.map(q => `<li>${esc(q.libelle)}</li>`).join('')}</ol></details>
      <button id="p-fichier" class="btn">Télécharger pour QGIS</button>` : ''}
      ${choix}</div>`;
  }

  function brancherPrepa(p, d) {
    const a = d.prepa;
    if (a?.geojson) {
      const c = e.prepa = L.map('plan-prepa', { zoomControl: false, attributionControl: false, scrollWheelZoom: false, zoomSnap: .25 });
      fond(c); zonesSur(c, a.zones);
      if (p.geojson) L.geoJSON(p.geojson, { interactive: false, style: { color: '#000', weight: 2, fill: false } }).addTo(c);
      c.fitBounds(L.geoJSON(a.geojson, { interactive: false, style: { color: '#f38030', weight: 3.5, dashArray: '9 6', fillColor: '#f38030', fillOpacity: .08 } }).addTo(c).getBounds(), { padding: [16, 16] });
      for (const q of a.points) L.marker([q.lat, q.lon], { interactive: false, icon: L.divIcon({ className: 'point', html: String(q.num), iconSize: [22, 22] }) }).addTo(c);
      $('#p-fichier').addEventListener('click', () => {
        const f = (geometry, properties) => ({ type: 'Feature', properties, geometry });
        telecharger(JSON.stringify({ type: 'FeatureCollection', features: [f(a.geojson, { nom: p.nom, statut: 'HYPOTHESE, a confirmer avec les villages' }),
          ...a.points.map(q => f({ type: 'Point', coordinates: [q.lon, q.lat] }, { num: q.num, libelle: q.libelle }))] }), 'application/geo+json', `preparation_${p.nom.replace(/[^\p{L}\p{N}]+/gu, '_')}.geojson`);
      });
    }
    const boite = fiche.querySelector('.choix'); if (!boite) return;
    let carte, repere, pos;
    const placer = (lat, lon, zoom) => { pos = [lon, lat]; repere ? repere.setLatLng([lat, lon]) : repere = L.circleMarker([lat, lon], { radius: 9, color: '#000', weight: 2, fillColor: '#f38030', fillOpacity: 1 }).addTo(carte); if (zoom) carte.setView([lat, lon], zoom); $('#p-demander').disabled = false; };
    const ouvrirCarte = () => {
      if (carte || !boite.open) return;
      carte = L.map('p-carte', { attributionControl: false }).setView([7.54, -5.55], 6); fond(carte);
      if (a) placer(a.lat, a.lon, 12);
      carte.on('click', ev => placer(ev.latlng.lat, ev.latlng.lng));
      fiche.addEventListener('close', () => carte.remove(), { once: true });
    };
    boite.addEventListener('toggle', ouvrirCarte); ouvrirCarte();
    let attente, trouves = [];
    $('#p-nom').addEventListener('input', ev => {
      clearTimeout(attente); const q = ev.target.value.trim();
      attente = setTimeout(async () => {
        if (q.length < 2) { $('#p-trouves').innerHTML = ''; return; }
        let r; try { r = await source.localites(q); } catch { $('#p-erreur').textContent = 'Recherche impossible. Vérifie ta connexion.'; return; }
        if (!$('#p-nom') || $('#p-nom').value.trim() !== q) return;
        trouves = r; $('#p-erreur').textContent = '';
        $('#p-trouves').innerHTML = r.map((l, i) => `<li><button type="button" data-i="${i}"><b>${esc(l.nom)}</b>${l.type === 'hamlet' ? ' (hameau)' : ''} <span class="doux">${esc([l.departement, l.region].filter(Boolean).join(', '))}</span></button></li>`).join('') || '<li class="doux">Pas trouvé. Touche sa place sur la carte.</li>';
      }, 300);
    });
    $('#p-trouves').addEventListener('click', ev => { const b = ev.target.closest('[data-i]'); if (!b) return; const l = trouves[b.dataset.i]; placer(l.lat, l.lon, 13); $('#p-nom').value = l.nom; $('#p-trouves').innerHTML = ''; });
    $('#p-demander').addEventListener('click', async ev => {
      ev.target.disabled = true;
      try { await source.preparer(p.uid, pos[0], pos[1]); fiche.close(); await ouvrir(p.uid); }
      catch (x) { $('#p-erreur').textContent = x.message; ev.target.disabled = false; }
    });
  }

  async function copier(p, village) {
    const t = `${village ? `Limite du village ${p.nom}` : `Parcelle ${p.num_demande} (${p.demandeur})`}\nÀ revoir :\n` + p.motifs.map(m => '- ' + m.texte).join('\n');
    try { await navigator.clipboard.writeText(t); $('#copier').textContent = 'Message copié, colle-le dans WhatsApp'; }
    catch { $('#copier').textContent = 'Copie impossible sur ce téléphone'; }
  }

  async function decider(p, validation, village) {
    const com = $('#commentaire').value.trim(), err = $('#erreur-decision');
    if (!com && validation === 'REJETEE') { err.textContent = "Écris un commentaire : l'agent doit savoir quoi corriger."; $('#commentaire').focus(); return; }
    if (!com && p.controle === 'A_CORRIGER') { err.textContent = 'Il reste des erreurs. Écris pourquoi tu valides quand même.'; $('#commentaire').focus(); return; }
    fiche.querySelectorAll('[data-d]').forEach(b => { b.disabled = true; });
    try { await source.decider(p.uid, validation, com, village); fiche.close(); await charger(); dire(`${village ? p.nom : p.num_demande} : ${(village ? DECISION_VILLAGE : DECISION)[validation].toLowerCase()}.`); }
    catch (x) { err.textContent = 'Enregistrement impossible : ' + x.message; fiche.querySelectorAll('[data-d]').forEach(b => { b.disabled = false; }); }
  }

  // ------------------------------------------------------------ réglages (chef)
  async function rendreReglages() {
    let eq;
    try { eq = await source.equipe(); } catch { $('#equipe').innerHTML = '<p class="erreur">Impossible de charger l\'équipe.</p>'; return; }
    $('#equipe').innerHTML = eq.map((m, i) => `<form class="carte-reglage" data-id="${esc(m.user_id)}"><b>${esc(m.email)}</b><div class="grille">
      <div><label for="n${i}">Nom</label><input id="n${i}" name="nom" value="${esc(m.nom)}"></div>
      <div><label for="a${i}">Nom d'agent</label><input id="a${i}" name="agent" value="${esc(m.agent)}"></div>
      <div><label for="r${i}">Rôle</label><select id="r${i}" name="role"><option value="agent">Agent</option><option value="chef"${m.role === 'chef' ? ' selected' : ''}>Chef d'équipe</option></select></div>
      <label class="case"><input type="checkbox" name="actif"${m.actif ? ' checked' : ''}>Accès ouvert</label></div>
      <button class="btn">Enregistrer</button><p class="erreur" role="alert"></p></form>`).join('');
  }
  $('#equipe').addEventListener('submit', async ev => {
    ev.preventDefault();
    const f = ev.target, p = f.querySelector('.erreur'), v = n => f.elements[n].value.trim() || null;
    try { await source.majMembre(f.dataset.id, { nom: v('nom'), agent: v('agent'), role: v('role'), actif: f.elements.actif.checked }); p.textContent = ''; f.querySelector('.btn').textContent = 'Enregistré'; }
    catch (x) { p.textContent = x.message; }
  });
  $('#form-village').addEventListener('submit', async ev => {
    ev.preventDefault();
    const err = $('#erreur-village'), fichier = $('#v-fichier').files[0]; err.textContent = '';
    let geo = null;
    if (fichier) {
      if (fichier.size > 5e6) { err.textContent = 'Fichier trop lourd (5 Mo au plus).'; return; }
      try { geo = JSON.parse(await fichier.text()); } catch { err.textContent = "Ce fichier n'est pas un GeoJSON."; return; }
    }
    try {
      await source.village({ p_region: $('#v-region').value, p_departement: $('#v-dep').value, p_sous_prefecture: $('#v-sp').value, p_nom: $('#v-nom').value, p_geojson: geo });
      ev.target.reset(); e.cadree = false; await charger(); dire('Village enregistré.'); scrollTo(0, 0);
    } catch (x) { err.textContent = x.message; }
  });

  // ------------------------------------------------------------ export (hors démo)
  $('#export').addEventListener('click', () => {
    const cols = ['num_demande', 'demandeur', 'village', 'agent', 'superficie_ha', 'perimetre_m', 'controle', 'validation', 'commentaire_chef', 'valide_par', 'valide_le'];
    const cel = x => { let t = String(x ?? ''); if (/^[=+\-@\t\r]/.test(t)) t = "'" + t; return '"' + t.replace(/"/g, '""') + '"'; };   // jamais lu comme une formule
    const lignes = [[...cols, 'motifs'], ...e.parcelles.map(p => [...cols.map(c => p[c]), p.motifs.map(m => m.texte).join(' | ')])];
    telecharger('\ufeff' + lignes.map(l => l.map(cel).join(';')).join('\r\n'), 'text/csv;charset=utf-8', 'parcelles.csv');
  });
  function telecharger(contenu, type, nom) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([contenu], { type }));
    a.download = nom; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }
  $('#form-couche').addEventListener('submit', async ev => {
    ev.preventDefault();
    const err = $('#erreur-couche'), f = $('#c-fichier').files[0], b = ev.target.querySelector('.btn'); err.textContent = '';
    if (f.size > 8e6) { err.textContent = 'Fichier trop lourd (8 Mo au plus). Garde seulement ta zone de travail.'; return; }
    let geo; try { geo = JSON.parse(await f.text()); } catch { err.textContent = "Ce fichier n'est pas un GeoJSON."; return; }
    b.disabled = true;
    try { const n = await source.couche({ p_type: $('#c-type').value, p_source: $('#c-source').value, p_geojson: geo }); ev.target.reset(); await charger(); dire(`Couche enregistrée : ${pluriel(n, 'zone')}.`); scrollTo(0, 0); }
    catch (x) { err.textContent = x.message; }
    b.disabled = false;
  });

  if (!source.demo) setInterval(() => { if (!document.hidden && e.moi && !fiche.open) charger(); }, 120000);
  if (!source.demo && 'serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
  demarrer().catch(() => { $('#appli').hidden = false; dire('Impossible de démarrer. Vérifie ta connexion.'); });
})();
