-- Execute uma vez após 01-base.sql e 02-configuracao.sql.
-- Sessões privadas do webhook; somente o servidor (service_role) acessa.
create table if not exists public.imobi_bot_sessions (
 session_key text primary key, agency_id uuid not null references public.agencies(id) on delete cascade,
 step integer not null default 0, data jsonb not null default '{}', last_message_id text,
 updated_at timestamptz not null default now()
);
alter table public.imobi_bot_sessions enable row level security;
revoke all on public.imobi_bot_sessions from public, anon, authenticated;
grant all on public.imobi_bot_sessions to service_role;
