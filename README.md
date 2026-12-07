# República Livre de Aurélia — site da micronação

Site estático (frontend) + Supabase (backend). Funciona no GitHub Pages.

## Arquivos
| Arquivo | O que é |
|---|---|
| `index.html` | Site público: símbolos, constituição, governo, pedido de cidadania, Assembleia Livre, moeda, notícias, FAQ |
| `admin.html` | Painel do Conselho: aprovar/recusar pedidos, publicar notícias, abrir votações |
| `api.js` | Camada de dados — usa Supabase se o `config.js` estiver preenchido, senão modo demo (localStorage) |
| `config.js` | URL e chave pública do Supabase |
| `supabase.sql` | Tabelas, regras de segurança (RLS) e funções do backend |

## Como ligar o backend
1. Crie um projeto em supabase.com.
2. SQL Editor → cole todo o `supabase.sql` → Run.
3. Authentication → Users → Add user (seu e-mail + senha). Depois rode:
   ```sql
   insert into public.admins(user_id) select id from auth.users where email = 'SEU-EMAIL';
   ```
4. Project Settings → API → copie a URL e a chave **anon/publishable** para o `config.js`.
   Nunca coloque a `service_role` no site.

## Como funciona
- **Pedido de cidadania**: o servidor gera número (`AUR-100001`…) e um código secreto, mostrado uma única vez. Só o hash do código fica no banco.
- **Consulta / voto**: o cidadão usa número + código. Só pedidos aprovados votam; um voto por proposta, alterável até o prazo. O voto é secreto — o público só vê o placar.
- **Admin**: login por e-mail/senha do Supabase; só quem está na tabela `admins` lê pedidos ou publica.
- Proteção simples contra spam: no máximo 30 pedidos por minuto no total.

## Publicar no GitHub Pages
Suba a pasta num repositório → Settings → Pages → branch `main`, pasta `/`.
