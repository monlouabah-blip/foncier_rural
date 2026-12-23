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
      if (village) return { sommets: DEMO.bornes.filter(s => s.village_uid === uid), voisins: DEMO.troncons.filter(v => v.village_uid === uid) };
      return { sommets: DEMO.sommets.filter(s => s.parcelle_uid === uid), voisins: DEMO.voisins.filter(v => v.parcelle_uid === uid) };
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
    async detail(uid, village) {
      if (village) {
        const [b, t] = await Promise.all([
          sb.from('bornes_carte').select('*').eq('village_uid', uid).order('num'),
          sb.from('troncons_village').select('*').eq('village_uid', uid).order('sommet_debut')]);
        return { sommets: ok(b), voisins: ok(t) };
      }
      const [s, v] = await Promise.all([
        sb.from('sommets_carte').select('*').eq('parcelle_uid', uid).order('num'),
        sb.from('voisins').select('*, ref_limites(libelle, signature_requise)').eq('parcelle_uid', uid).order('sommet_debut')]);
      return { sommets: ok(s), voisins: ok(v).map(x => ({ ...x, ...x.ref_limites })) };
    },
    async equipe() { return ok(await sb.from('profils').select('user_id, email, nom, role, actif, agent').order('email')); },
    async majMembre(id, champs) { if (!ok(await sb.from('profils').update(champs).eq('user_id', id).select('user_id')).length) throw new Error('Seul le chef peut le faire.'); },
    async village(v) { ok(await sb.rpc('enregistrer_village', v)); },
    async decider(uid, validation, commentaire, village) {
      // Le nom et l'heure de la décision sont écrits par la base
      const d = ok(await sb.from(village ? 'villages' : 'parcelles').update({ validation, commentaire_chef: commentaire || null }).eq('uid', uid).select('uid'));
      if (!d.length) throw new Error('Seul le chef peut décider.');
    },
  };
}
