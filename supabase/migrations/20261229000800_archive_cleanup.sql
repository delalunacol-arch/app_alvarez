begin;
alter table public.monthly_archives add column revision bigint not null default 0;
create table raices_private.period_revisions(family_id uuid not null, period date not null, revision bigint not null,primary key(family_id,period));
create function raices_private.revise_period() returns trigger language plpgsql security definer set search_path='' as $$begin
 insert into raices_private.period_revisions values(new.family_id,date_trunc('month',new.day)::date,1)
 on conflict(family_id,period) do update set revision=raices_private.period_revisions.revision+1;return new;
end;$$;
create trigger revise_movement after insert or update on public.household_movements for each row execute function raices_private.revise_period();
create trigger revise_event after insert on public.event_contributions for each row execute function raices_private.revise_period();
create function public.report_revision(p_family uuid,p_month date) returns bigint language sql stable security definer set search_path='' as $$
 select case when public.current_household_role(p_family)='admin' then coalesce((select revision from raices_private.period_revisions where family_id=p_family and period=p_month),0) end;$$;
revoke insert(family_id,period,format,images) on public.monthly_archives from authenticated;
create function public.confirm_archive(p_family uuid,p_month date,p_revision bigint,p_format text,p_images int) returns void language plpgsql security definer set search_path='' as $$begin
 if public.current_household_role(p_family) is distinct from 'admin' or public.report_revision(p_family,p_month) is distinct from p_revision then raise exception 'El mes cambió. Vuelve a exportar.';end if;
 insert into public.monthly_archives(family_id,period,format,images,revision) values(p_family,p_month,p_format,p_images,p_revision);end;$$;
revoke all on function public.report_revision(uuid,date),public.confirm_archive(uuid,date,bigint,text,int),raices_private.revise_period() from public,anon,authenticated;
grant execute on function public.report_revision(uuid,date),public.confirm_archive(uuid,date,bigint,text,int) to authenticated;
create function public.month_backed_up(p_family uuid,p_month date) returns boolean language sql stable security definer set search_path='' as $$
select public.current_household_role(p_family) in ('admin','familiar_principal') and exists(
 select from public.monthly_archives a where a.family_id=p_family and a.period=p_month and a.format='PDF'
 and a.images=(select count(*) from public.receipts r where r.family_id=p_family and r.id in (
 select id from public.household_movements where family_id=p_family and day>=p_month and day<p_month+interval '1 month' union all
 select id from public.event_contributions where family_id=p_family and day>=p_month and day<p_month+interval '1 month'))
 and a.revision=coalesce((select revision from raices_private.period_revisions where family_id=p_family and period=p_month),0));$$;
revoke all on function public.month_backed_up(uuid,date) from public,anon;
grant execute on function public.month_backed_up(uuid,date) to authenticated;
create function public.cleanup_candidates(p_dry boolean default true) returns table(id uuid,path text) language plpgsql security definer set search_path='' as $$begin
 if p_dry then return query select r.id,r.path from public.receipts r where r.path is not null and not r.hold_evidence and r.evidence_expires_at<=now() order by r.evidence_expires_at limit 100;
 else return query with candidates as (select r.id from public.receipts r where r.path is not null and not r.hold_evidence and r.evidence_expires_at<=now() and (r.claim_at is null or r.claim_at<now()-interval '15 minutes') order by r.evidence_expires_at limit 100 for update skip locked) update public.receipts r set claim_at=now() from candidates c where r.id=c.id returning r.id,r.path;
 end if;end;$$;
create function public.finish_cleanup(p_id uuid,p_path text) returns void language sql security definer set search_path='' as $$
 update public.receipts r set path=null,purged_at=now(),claim_at=null where r.id=p_id and r.path=p_path and r.claim_at is not null and not r.hold_evidence and not exists(select from storage.objects o where o.name=p_path and o.bucket_id='raices-evidence');$$;
revoke all on function public.cleanup_candidates(boolean),public.finish_cleanup(uuid,text) from public,anon,authenticated;
grant execute on function public.cleanup_candidates(boolean),public.finish_cleanup(uuid,text) to service_role;
commit;
