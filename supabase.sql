-- =====================================================================
-- REPÚBLICA LIVRE DE AURÉLIA — backend no Supabase (Postgres + Auth)
-- Como usar: Supabase → SQL Editor → New query → cole TUDO → Run.
-- Pode rodar de novo sem problema (é idempotente).
-- Segurança: toda regra fica aqui (RLS + funções). A chave "anon/publishable"
-- do config.js pode ficar pública; NUNCA coloque a service_role no site.
--
-- Depois de rodar, crie seu usuário admin:
--   1) Authentication → Users → Add user (e-mail + senha)
--   2) Rode:  insert into public.admins(user_id)
--             select id from auth.users where email = 'SEU-EMAIL-AQUI';
-- =====================================================================
create extension if not exists pgcrypto with schema extensions;

-- ---------- TABELAS ----------
create sequence if not exists public.pedido_seq start 100001;

create table if not exists public.admins(
  user_id uuid primary key references auth.users on delete cascade
);

create table if not exists public.pedidos(
  id uuid primary key default gen_random_uuid(),
  numero text not null unique,
  codigo_hash text not null,
  nome text not null check (char_length(nome) between 3 and 80),
  pais text not null check (char_length(pais) between 2 and 60),
  nasc date not null check (nasc > date '1900-01-01' and nasc < current_date),
  tipo text not null check (tipo in ('Cidadania','E-residência','Cidadania + E-residência')),
  email text check (email is null or (char_length(email) <= 120 and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$')),
  motivo text not null default '' check (char_length(motivo) <= 600),
  status text not null default 'pendente' check (status in ('pendente','aprovado','recusado')),
  decidido_em timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.noticias(
  id uuid primary key default gen_random_uuid(),
  titulo text not null check (char_length(titulo) between 3 and 120),
  resumo text not null check (char_length(resumo) between 3 and 600),
  publicado_em date not null default current_date,
  created_at timestamptz not null default now()
);

create table if not exists public.propostas(
  id uuid primary key default gen_random_uuid(),
  titulo text not null check (char_length(titulo) between 3 and 120),
  texto text not null default '' check (char_length(texto) <= 2000),
  prazo timestamptz not null,
  created_at timestamptz not null default now()
);

create table if not exists public.votos(
  proposta_id uuid not null references public.propostas on delete cascade,
  pedido_id uuid not null references public.pedidos on delete cascade,
  voto boolean not null,
  created_at timestamptz not null default now(),
  primary key (proposta_id, pedido_id)
);

-- ---------- RLS ----------
alter table public.admins   enable row level security;
alter table public.pedidos  enable row level security;
alter table public.noticias enable row level security;
alter table public.propostas enable row level security;
alter table public.votos    enable row level security;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.admins where user_id = auth.uid());
$$;

drop policy if exists "admin ve a si" on public.admins;
create policy "admin ve a si" on public.admins for select using (user_id = auth.uid());

-- pedidos: só admin lê e decide. Público cria pela função solicitar_cidadania.
drop policy if exists "admin le pedidos" on public.pedidos;
create policy "admin le pedidos" on public.pedidos for select using (public.is_admin());
drop policy if exists "admin decide pedidos" on public.pedidos;
create policy "admin decide pedidos" on public.pedidos for update using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admin apaga pedidos" on public.pedidos;
create policy "admin apaga pedidos" on public.pedidos for delete using (public.is_admin());

-- notícias e propostas: todos leem, admin escreve.
drop policy if exists "todos leem noticias" on public.noticias;
create policy "todos leem noticias" on public.noticias for select using (true);
drop policy if exists "admin escreve noticias" on public.noticias;
create policy "admin escreve noticias" on public.noticias for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists "todos leem propostas" on public.propostas;
create policy "todos leem propostas" on public.propostas for select using (true);
drop policy if exists "admin escreve propostas" on public.propostas;
create policy "admin escreve propostas" on public.propostas for all using (public.is_admin()) with check (public.is_admin());

-- votos: ninguém lê direto (voto secreto); placar sai pela função listar_propostas.

-- ---------- FUNÇÕES PÚBLICAS ----------
-- Cria o pedido e devolve número + código secreto (mostrado UMA vez ao cidadão).
create or replace function public.solicitar_cidadania(
  p_nome text, p_pais text, p_nasc date, p_tipo text, p_email text default null, p_motivo text default '')
returns table(numero text, codigo text)
language plpgsql security definer set search_path = public, extensions as $$
declare v_num text; v_cod text;
begin
  -- limite simples contra spam: no máx. 30 pedidos por minuto no total
  if (select count(*) from public.pedidos where created_at > now() - interval '1 minute') >= 30 then
    raise exception 'Muitos pedidos agora. Tente em um minuto.';
  end if;
  v_num := 'AUR-' || nextval('public.pedido_seq')::text;
  v_cod := upper(substr(encode(gen_random_bytes(8),'hex'),1,10));
  insert into public.pedidos(numero,codigo_hash,nome,pais,nasc,tipo,email,motivo)
  values (v_num, crypt(v_cod, gen_salt('bf')), trim(p_nome), trim(p_pais), p_nasc, p_tipo,
          nullif(trim(coalesce(p_email,'')),''), coalesce(p_motivo,''));
  return query select v_num, v_cod;
end $$;

-- Consulta de status: exige número + código.
create or replace function public.consultar_pedido(p_numero text, p_codigo text)
returns table(nome text, tipo text, status text, criado date)
language sql stable security definer set search_path = public, extensions as $$
  select p.nome, p.tipo, p.status, p.created_at::date from public.pedidos p
  where p.numero = upper(trim(p_numero)) and p.codigo_hash = crypt(upper(trim(p_codigo)), p.codigo_hash);
$$;

-- Votação na Assembleia Livre: só cidadãos aprovados, um voto por proposta (pode mudar até o prazo).
create or replace function public.votar(p_numero text, p_codigo text, p_proposta uuid, p_voto boolean)
returns text
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid; v_status text; v_prazo timestamptz;
begin
  select p.id, p.status into v_id, v_status from public.pedidos p
  where p.numero = upper(trim(p_numero)) and p.codigo_hash = crypt(upper(trim(p_codigo)), p.codigo_hash);
  if v_id is null then raise exception 'Número ou código inválido.'; end if;
  if v_status <> 'aprovado' then raise exception 'Só cidadãos com pedido aprovado podem votar.'; end if;
  select prazo into v_prazo from public.propostas where id = p_proposta;
  if v_prazo is null then raise exception 'Proposta não encontrada.'; end if;
  if v_prazo < now() then raise exception 'A votação desta proposta já encerrou.'; end if;
  insert into public.votos(proposta_id,pedido_id,voto) values (p_proposta,v_id,p_voto)
  on conflict (proposta_id,pedido_id) do update set voto = excluded.voto, created_at = now();
  return 'Voto registrado.';
end $$;

-- Propostas com placar (contagem agregada, sem revelar quem votou).
create or replace function public.listar_propostas()
returns table(id uuid, titulo text, texto text, prazo timestamptz, sim bigint, nao bigint)
language sql stable security definer set search_path = public as $$
  select pr.id, pr.titulo, pr.texto, pr.prazo,
         count(v.*) filter (where v.voto), count(v.*) filter (where not v.voto)
  from public.propostas pr left join public.votos v on v.proposta_id = pr.id
  group by pr.id order by pr.prazo desc;
$$;

-- Números públicos da república.
create or replace function public.estatisticas()
returns table(cidadaos bigint, pedidos bigint, eresidentes bigint, paises bigint)
language sql stable security definer set search_path = public as $$
  select count(*) filter (where status='aprovado' and tipo <> 'E-residência'),
         count(*),
         count(*) filter (where status='aprovado' and tipo <> 'Cidadania'),
         count(distinct lower(pais)) filter (where status='aprovado')
  from public.pedidos;
$$;

revoke all on function public.solicitar_cidadania(text,text,date,text,text,text) from public;
revoke all on function public.consultar_pedido(text,text) from public;
revoke all on function public.votar(text,text,uuid,boolean) from public;
revoke all on function public.listar_propostas() from public;
revoke all on function public.estatisticas() from public;
grant execute on function public.solicitar_cidadania(text,text,date,text,text,text) to anon, authenticated;
grant execute on function public.consultar_pedido(text,text) to anon, authenticated;
grant execute on function public.votar(text,text,uuid,boolean) to anon, authenticated;
grant execute on function public.listar_propostas() to anon, authenticated;
grant execute on function public.estatisticas() to anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;

-- ---------- CONTEÚDO INICIAL ----------
insert into public.noticias(titulo,resumo,publicado_em)
select * from (values
  ('Aurélia é proclamada','Conselho fundador lê a Declaração de Independência e hasteia a bandeira pela primeira vez.', date '2026-12-07'),
  ('Abertos os pedidos de cidadania','O registro digital começa a receber pedidos de pessoas de todos os continentes.', date '2026-12-15')
) as v(t,r,d) where not exists (select 1 from public.noticias);

insert into public.propostas(titulo,texto,prazo)
select 'Adotar o Aurel como moeda de referência','O Aurel passa a ser a unidade usada nas contas públicas da república. Outras moedas continuam aceitas livremente.', now() + interval '30 days'
where not exists (select 1 from public.propostas);
