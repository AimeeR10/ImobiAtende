-- Execute AFTER base.sql on a new project, or on the existing compatible project.
-- Existing accounts start pending; activate them manually after payment.
alter table public.agencies add column if not exists subscription_until timestamptz;
alter table public.properties add column if not exists image_url text not null default '';
alter table public.properties add column if not exists published boolean not null default true;
-- Subscription cannot be edited by a customer.
revoke update on public.agencies from authenticated;
grant update(name,city,phone) on public.agencies to authenticated;
revoke insert on public.agencies from authenticated;
-- Agency is created by a trusted trigger on signup (also handles existing accounts).
create or replace function public.create_agency() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if coalesce(new.raw_user_meta_data->>'agency_name','') <> '' then
 insert into public.agencies(id,name,city,phone) values(new.id,left(new.raw_user_meta_data->>'agency_name',120),left(coalesce(new.raw_user_meta_data->>'agency_city',''),100),left(coalesce(new.raw_user_meta_data->>'agency_phone',''),30)) on conflict(id) do nothing;
 end if; return new;
end $$;
revoke all on function public.create_agency() from public;
drop trigger if exists imobi_create_agency on auth.users;
create trigger imobi_create_agency after insert on auth.users for each row execute function public.create_agency();
-- Existing users can create their own agency once, but never set subscription.
grant insert(id,name,city,phone) on public.agencies to authenticated;
create or replace function public.active_agency(p uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.agencies where id=p and subscription_until>now());
$$;
revoke all on function public.active_agency(uuid) from public;
grant execute on function public.active_agency(uuid) to authenticated,anon;
-- Restrictive policies apply in addition to existing owner policies.
create policy imobi_active_props on public.properties as restrictive for all to authenticated using(public.active_agency(agency_id)) with check(public.active_agency(agency_id));
create policy imobi_active_leads on public.leads as restrictive for all to authenticated using(public.active_agency(agency_id)) with check(public.active_agency(agency_id));
create policy imobi_active_logs on public.attendances as restrictive for all to authenticated using(public.active_agency(agency_id)) with check(public.active_agency(agency_id));
create or replace function public.public_catalog(p_agency uuid) returns jsonb language sql security definer set search_path='' as $$
 select jsonb_build_object('agency',jsonb_build_object('id',a.id,'name',a.name,'city',a.city,'phone',a.phone),
 'props',coalesce((select jsonb_agg(to_jsonb(p)-'agency_id') from public.properties p where p.agency_id=a.id and p.published),'[]'::jsonb))
 from public.agencies a where a.id=p_agency and public.active_agency(a.id);
$$;
-- Preserve the original submission validation, with subscription check.
alter function public.submit_lead(uuid,text,text,text,text,numeric,text,text) rename to imobi_submit_lead_internal;
revoke all on function public.imobi_submit_lead_internal(uuid,text,text,text,text,numeric,text,text) from public,anon,authenticated;
create function public.submit_lead(p_agency uuid,p_name text,p_phone text,p_city text,p_type text,p_budget numeric,p_intent text,p_notes text) returns text language plpgsql security definer set search_path='' as $$
begin
 if not public.active_agency(p_agency) then raise exception 'Imobiliária indisponível'; end if;
 return public.imobi_submit_lead_internal(p_agency,p_name,p_phone,p_city,p_type,p_budget,p_intent,p_notes);
end $$;
revoke all on function public.submit_lead(uuid,text,text,text,text,numeric,text,text) from public;
grant execute on function public.submit_lead(uuid,text,text,text,text,numeric,text,text) to anon,authenticated;
-- Public images only: never upload private client documents here.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('imobi-fotos','imobi-fotos',true,5242880,array['image/jpeg','image/png','image/webp']) on conflict(id) do nothing;
create policy imobi_photo_insert on storage.objects for insert to authenticated with check(bucket_id='imobi-fotos' and (storage.foldername(name))[1]=(select auth.uid())::text and public.active_agency((select auth.uid())));
create policy imobi_photo_delete on storage.objects for delete to authenticated using(bucket_id='imobi-fotos' and (storage.foldername(name))[1]=(select auth.uid())::text);
