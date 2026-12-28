-- Execute no SQL Editor do Supabase em um projeto novo.
create table public.agencies (
 id uuid primary key references auth.users(id) on delete cascade,
 name text not null, city text not null, phone text not null
);
create table public.properties (
 id uuid primary key default gen_random_uuid(), agency_id uuid not null references public.agencies(id) on delete cascade,
 title text not null, city text not null, area text not null default '', type text not null check(type in ('Compra','Aluguel')),
 price numeric not null check(price >= 0), rooms integer not null default 0 check(rooms>=0), link text not null default '', description text not null default ''
);
create table public.leads (
 id uuid primary key default gen_random_uuid(), agency_id uuid not null references public.agencies(id) on delete cascade,
 name text not null, phone text not null, city text not null, type text not null check(type in ('Compra','Aluguel')),
 budget numeric not null check(budget>=0), intent text not null check(intent in ('Quero agora','Em análise','Sem interesse agora')),
 status text not null check(status in ('Qualificado','Em análise','Sem interesse agora')), notes text not null default '', created_at timestamptz not null default now()
);
create table public.attendances (
 id uuid primary key default gen_random_uuid(), agency_id uuid not null references public.agencies(id) on delete cascade,
 lead_id uuid not null references public.leads(id) on delete cascade, summary text not null, created_at timestamptz not null default now()
);
create index on public.properties(agency_id); create index on public.leads(agency_id); create index on public.attendances(agency_id);
alter table public.agencies enable row level security;
alter table public.properties enable row level security;
alter table public.leads enable row level security;
alter table public.attendances enable row level security;
revoke all on public.agencies,public.properties,public.leads,public.attendances from anon,authenticated;
grant select,insert,update,delete on public.agencies,public.properties,public.leads,public.attendances to authenticated;
create policy agency_owner on public.agencies for all to authenticated using(id=(select auth.uid())) with check(id=(select auth.uid()));
create policy property_owner on public.properties for all to authenticated using(agency_id=(select auth.uid())) with check(agency_id=(select auth.uid()));
create policy lead_owner on public.leads for all to authenticated using(agency_id=(select auth.uid())) with check(agency_id=(select auth.uid()));
-- Prevent cross-tenant references in attendance records.
alter table public.leads add constraint leads_agency_id_id unique(agency_id,id);
alter table public.attendances drop constraint attendances_lead_id_fkey;
alter table public.attendances add constraint attendance_lead_tenant foreign key(agency_id,lead_id) references public.leads(agency_id,id) on delete cascade;
create policy attendance_owner on public.attendances for all to authenticated using(agency_id=(select auth.uid())) with check(agency_id=(select auth.uid()));
-- Public catalog exposes only agency contact and published property fields, never leads.
create function public.public_catalog(p_agency uuid) returns jsonb language sql security definer set search_path='' as $$
 select jsonb_build_object('agency',jsonb_build_object('id',a.id,'name',a.name,'city',a.city,'phone',a.phone),
 'props',coalesce((select jsonb_agg(to_jsonb(p) - 'agency_id') from public.properties p where p.agency_id=a.id),'[]'::jsonb))
 from public.agencies a where a.id=p_agency;
$$;
-- Public lead submission: status is calculated on the server.
create function public.submit_lead(p_agency uuid,p_name text,p_phone text,p_city text,p_type text,p_budget numeric,p_intent text,p_notes text) returns text language plpgsql security definer set search_path='' as $$
declare s text; lid uuid;
begin
 if not exists(select 1 from public.agencies where id=p_agency) then raise exception 'Imobiliária não encontrada'; end if;
 if p_name is null or length(trim(p_name)) not between 2 and 120 or p_phone is null or length(regexp_replace(p_phone,'[^0-9]','','g')) not between 10 and 15 or p_city is null or length(trim(p_city)) not between 2 and 100 or p_budget is null or p_budget<0 or p_budget>1000000000 or p_type is null or p_type not in ('Compra','Aluguel') or p_intent is null or p_intent not in ('Quero agora','Em análise','Sem interesse agora') or length(coalesce(p_notes,''))>2000 then raise exception 'Dados inválidos'; end if;
 s:=case p_intent when 'Quero agora' then 'Qualificado' when 'Sem interesse agora' then 'Sem interesse agora' else 'Em análise' end;
 insert into public.leads(agency_id,name,phone,city,type,budget,intent,status,notes) values(p_agency,trim(p_name),p_phone,trim(p_city),p_type,p_budget,p_intent,s,coalesce(p_notes,'')) returning id into lid;
 insert into public.attendances(agency_id,lead_id,summary) values(p_agency,lid,'Captação pelo catálogo público: '||s);
 return s;
end; $$;
revoke all on function public.public_catalog(uuid) from public;
revoke all on function public.submit_lead(uuid,text,text,text,text,numeric,text,text) from public;
grant execute on function public.public_catalog(uuid) to anon,authenticated;
grant execute on function public.submit_lead(uuid,text,text,text,text,numeric,text,text) to anon,authenticated;
