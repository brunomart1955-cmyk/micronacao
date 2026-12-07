// Camada de dados de Aurélia. Mesma interface nos dois modos:
//  • NUVEM: Supabase (config.js preenchido) — regras em supabase.sql
//  • DEMO:  localStorage deste navegador
(function(){
const CFG = window.AURELIA_CONFIG || {};
const CLOUD = !!(CFG.supabaseUrl && CFG.supabaseAnonKey && window.supabase);
const sb = CLOUD ? window.supabase.createClient(CFG.supabaseUrl, CFG.supabaseAnonKey) : null;

const chk = ({data, error}) => { if (error) throw new Error(error.message); return data; };

// ---------------- NUVEM ----------------
const cloud = {
  async stats(){ return chk(await sb.rpc('estatisticas'))[0]; },
  async noticias(){ return chk(await sb.from('noticias').select('*').order('publicado_em',{ascending:false}).limit(12)); },
  async propostas(){ return chk(await sb.rpc('listar_propostas')); },
  async solicitar(d){ return chk(await sb.rpc('solicitar_cidadania',{p_nome:d.nome,p_pais:d.pais,p_nasc:d.nasc,p_tipo:d.tipo,p_email:d.email||null,p_motivo:d.motivo||''}))[0]; },
  async consultar(n,c){ return chk(await sb.rpc('consultar_pedido',{p_numero:n,p_codigo:c}))[0] || null; },
  async votar(n,c,id,v){ return chk(await sb.rpc('votar',{p_numero:n,p_codigo:c,p_proposta:id,p_voto:v})); },
  admin: {
    async login(email, senha){ chk(await sb.auth.signInWithPassword({email, password:senha}));
      if (!chk(await sb.rpc('is_admin'))) { await sb.auth.signOut(); throw new Error('Este usuário não é administrador.'); } },
    async logout(){ await sb.auth.signOut(); },
    async logado(){ const {data} = await sb.auth.getSession(); return !!data.session && !!chk(await sb.rpc('is_admin')); },
    async pedidos(status){ let q = sb.from('pedidos').select('id,numero,nome,pais,nasc,tipo,email,motivo,status,created_at').order('created_at',{ascending:false}).limit(500);
      if (status) q = q.eq('status', status); return chk(await q); },
    async decidir(id, status){ chk(await sb.from('pedidos').update({status, decidido_em:new Date().toISOString()}).eq('id', id)); },
    async publicar(n){ chk(await sb.from('noticias').insert(n)); },
    async apagarNoticia(id){ chk(await sb.from('noticias').delete().eq('id', id)); },
    async criarProposta(p){ chk(await sb.from('propostas').insert(p)); },
    async apagarProposta(id){ chk(await sb.from('propostas').delete().eq('id', id)); }
  }
};

// ---------------- DEMO ----------------
const K = 'aurelia-demo-db';
const seed = () => ({ seq:100001, pedidos:[], votos:[],
  noticias:[
    {id:'n1',titulo:'Aurélia é proclamada',resumo:'Conselho fundador lê a Declaração de Independência e hasteia a bandeira pela primeira vez.',publicado_em:'2026-12-07'},
    {id:'n2',titulo:'Abertos os pedidos de cidadania',resumo:'O registro digital começa a receber pedidos de pessoas de todos os continentes.',publicado_em:'2026-12-15'}],
  propostas:[{id:'p1',titulo:'Adotar o Aurel como moeda de referência',texto:'O Aurel passa a ser a unidade usada nas contas públicas da república. Outras moedas continuam aceitas livremente.',prazo:new Date(Date.now()+30*864e5).toISOString()}]});
let mem = null;
const load = () => { if (mem) return mem; try { mem = JSON.parse(localStorage.getItem(K)) || seed(); } catch(e){ mem = seed(); } return mem; };
const save = () => { try { localStorage.setItem(K, JSON.stringify(mem)); } catch(e){} };
const uid = () => Math.random().toString(36).slice(2,10);
const achar = (n,c) => load().pedidos.find(p => p.numero === String(n).trim().toUpperCase() && p.codigo === String(c).trim().toUpperCase());

const demo = {
  async stats(){ const a = load().pedidos.filter(p=>p.status==='aprovado');
    return { cidadaos:a.filter(p=>p.tipo!=='E-residência').length, pedidos:load().pedidos.length,
      eresidentes:a.filter(p=>p.tipo!=='Cidadania').length, paises:new Set(a.map(p=>p.pais.toLowerCase())).size }; },
  async noticias(){ return [...load().noticias].sort((a,b)=>b.publicado_em.localeCompare(a.publicado_em)); },
  async propostas(){ const db = load(); return db.propostas.map(p => ({...p,
      sim:db.votos.filter(v=>v.p===p.id&&v.v).length, nao:db.votos.filter(v=>v.p===p.id&&!v.v).length})); },
  async solicitar(d){ const db = load(); const numero = 'AUR-'+(db.seq++); const codigo = uid().toUpperCase().padEnd(8,'X').slice(0,10);
    db.pedidos.unshift({id:uid(),numero,codigo,...d,status:'pendente',created_at:new Date().toISOString()}); save(); return {numero, codigo}; },
  async consultar(n,c){ const p = achar(n,c); return p ? {nome:p.nome,tipo:p.tipo,status:p.status,criado:p.created_at.slice(0,10)} : null; },
  async votar(n,c,id,v){ const p = achar(n,c); if (!p) throw new Error('Número ou código inválido.');
    if (p.status !== 'aprovado') throw new Error('Só cidadãos com pedido aprovado podem votar.');
    const pr = load().propostas.find(x=>x.id===id); if (!pr) throw new Error('Proposta não encontrada.');
    if (new Date(pr.prazo) < new Date()) throw new Error('A votação desta proposta já encerrou.');
    const db = load(); db.votos = db.votos.filter(x=>!(x.p===id&&x.q===p.id)); db.votos.push({p:id,q:p.id,v}); save(); return 'Voto registrado.'; },
  admin: {
    async login(){ sessionStorage.setItem('aurelia-adm','1'); },
    async logout(){ sessionStorage.removeItem('aurelia-adm'); },
    async logado(){ try { return sessionStorage.getItem('aurelia-adm')==='1'; } catch(e){ return false; } },
    async pedidos(status){ return load().pedidos.filter(p=>!status||p.status===status); },
    async decidir(id,status){ const p = load().pedidos.find(x=>x.id===id); if (p){ p.status = status; save(); } },
    async publicar(n){ load().noticias.push({id:uid(),...n}); save(); },
    async apagarNoticia(id){ const db = load(); db.noticias = db.noticias.filter(x=>x.id!==id); save(); },
    async criarProposta(p){ load().propostas.unshift({id:uid(),...p}); save(); },
    async apagarProposta(id){ const db = load(); db.propostas = db.propostas.filter(x=>x.id!==id); db.votos = db.votos.filter(v=>v.p!==id); save(); }
  }
};

const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
window.Aurelia = Object.assign(CLOUD ? cloud : demo, { CLOUD, esc });
})();
