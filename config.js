// Configuração do backend (Supabase → Project Settings → API).
// • Vazio      → o site roda em MODO DEMO (dados só neste navegador).
// • Preenchido → MODO NUVEM: pedidos, votos e notícias reais e compartilhados.
// A chave "anon"/"publishable" foi feita para ficar no navegador: quem protege
// os dados são as regras (RLS) do supabase.sql. NUNCA coloque a service_role aqui.
window.AURELIA_CONFIG = {
  supabaseUrl: '',      // ex.: 'https://abcdxyz.supabase.co'
  supabaseAnonKey: ''   // ex.: 'sb_publishable_…' ou 'eyJhbGciOiJIU…'
};
