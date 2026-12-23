/* D'où viennent les données : la démo (data/demo.js) ou Supabase. Les deux ont les mêmes fonctions. */
window.creerSource = cfg => cfg.DEMO ? sourceDemo() : sourceSupabase(cfg);

function sourceDemo() {
  const CLE = 'foncier-demo-decisions';
  let decisions = {};
  try { decisions = JSON.parse(localStorage.getItem(CLE)) || {}; } catch { /* navigateur sans stockage */ }
  return {
    demo: true,
    async session() { return { nom: 'Chef DEMO', role: 'chef' }; },
    async tout() {
      return { villages: DEMO.villages.map(v => ({ ...v, ...decisions[v.uid] })), parcelles: DEMO.parcelles.map(p => ({ ...p, ...decisions[p.uid] })) };
    },
    async detail(uid, village) {
      if (village) {
        const a = DEMO.preparations.find(x => x.village_uid === uid);
        return { sommets: DEMO.bornes.filter(s => s.village_uid === uid), voisins: DEMO.troncons.filter(v => v.village_uid === uid), zones: DEMO.zones, prepa: a && { ...a, zones: DEMO.zones } };
      }
      return { sommets: DEMO.sommets.filter(s => s.parcelle_uid === uid), voisins: DEMO.voisins.filter(v => v.parcelle_uid === uid), zones: DEMO.zones };
    },
    async decider(uid, validation, commentaire) {
      decisions[uid] = { validation, commentaire_chef: commentaire || null, valide_par: 'Chef DEMO', valide_le: new Date().toISOString() };
      try { localStorage.setItem(CLE, JSON.stringify(decisions)); } catch { /* gardé en mémoire seulement */ }
    },
  };
}

function sourceSupabase(cfg) {
  const sb = supabase.createClient(cfg.SUPABASE_URL, cfg.SUPABASE_ANON_KEY, { db: { schema: 'foncier' } });
  const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };
  // L'API renvoie 1000 lignes au plus par appel : on lit page par page
  async function pages(vue, tri) {
    const lignes = [];
    for (let i = 0; ; i += 1000) {
      const d = ok(await sb.from(vue).select('*').order(tri).order('uid').range(i, i + 999));
      lignes.push(...d);
      if (d.length < 1000) return lignes;
    }
  }
  const zones = async uid => ok(await sb.rpc('zones_autour', { p_village: uid }));
  return {
    async session() {
      const { data: { session } } = await sb.auth.getSession();
      if (!session) return null;
      const p = ok(await sb.from('profils').select('*').eq('user_id', session.user.id).maybeSingle());
      return { nom: p?.nom || session.user.email, role: p?.role || 'agent', lie: !!(p?.actif && (p.role === 'chef' || p.agent)) };
    },
    async connecter(email, password) { ok(await sb.auth.signInWithPassword({ email, password })); },
    async quitter() { await sb.auth.signOut(); },
    async tout() {
      const [villages, parcelles] = await Promise.all([pages('controle_villages', 'nom'), pages('controle_parcelles', 'num_demande')]);
      return { villages, parcelles };
    },
    async detail(uid, village, villageUid) {
      if (village) {
        const [b, t, a, z] = await Promise.all([
          sb.from('bornes_carte').select('*').eq('village_uid', uid).order('num'),
          sb.from('troncons_village').select('*').eq('village_uid', uid).order('sommet_debut'),
          sb.from('preparations_carte').select('*').eq('village_uid', uid).maybeSingle(), zones(uid)]);
        const prepa = ok(a);
        return { sommets: ok(b), voisins: ok(t), zones: z.filter(x => x.officielle || x.type === 'PROTEGE'), prepa: prepa && { ...prepa, zones: z } };
      }
      const [s, v, z] = await Promise.all([
        sb.from('sommets_carte').select('*').eq('parcelle_uid', uid).order('num'),
        sb.from('voisins').select('*, ref_limites(libelle, signature_requise)').eq('parcelle_uid', uid).order('sommet_debut'), zones(villageUid)]);
      return { sommets: ok(s), voisins: ok(v).map(x => ({ ...x, ...x.ref_limites })), zones: z };
    },
    async equipe() { return ok(await sb.from('profils').select('user_id, email, nom, role, actif, agent').order('email')); },
    async majMembre(id, champs) { if (!ok(await sb.from('profils').update(champs).eq('user_id', id).select('user_id')).length) throw new Error('Seul le chef peut le faire.'); },
    async localites(nom) { return ok(await sb.rpc('chercher_localite', { p_nom: nom })); },
    async preparer(uid, lon, lat) { ok(await sb.rpc('demander_preparation', { p_village: uid, p_lon: lon, p_lat: lat })); },
    async couche(c) { return ok(await sb.rpc('enregistrer_zones', c)); },
    async village(v) { ok(await sb.rpc('enregistrer_village', v)); },
    async decider(uid, validation, commentaire, village) {
      // Le nom et l'heure de la décision sont écrits par la base
      const d = ok(await sb.from(village ? 'villages' : 'parcelles').update({ validation, commentaire_chef: commentaire || null }).eq('uid', uid).select('uid'));
      if (!d.length) throw new Error('Seul le chef peut décider.');
    },
  };
}
