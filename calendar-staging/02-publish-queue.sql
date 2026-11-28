-- STAGED ONLY. Apply after schema verification and security tests on Connect, never Manny.
begin;
create table public.connect_calendar_publish_jobs (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 target_kind text not null check(target_kind in ('release','promotion')),
 target_id text not null check(char_length(target_id)<=100),
 expected_updated_at timestamptz not null,
 publish_at timestamptz not null,
 publish boolean not null,
 status text not null default 'queued' check(status in ('queued','done','blocked')),
 result text
);
create index connect_calendar_publish_due on public.connect_calendar_publish_jobs(publish_at) where status='queued';
create unique index connect_calendar_one_queued_target on public.connect_calendar_publish_jobs(owner_id,target_kind,target_id) where status='queued';
alter table public.connect_calendar_publish_jobs enable row level security;
revoke all on public.connect_calendar_publish_jobs from public,anon,authenticated;
grant select,delete on public.connect_calendar_publish_jobs to authenticated;
grant insert(owner_id,target_kind,target_id,expected_updated_at,publish_at,publish) on public.connect_calendar_publish_jobs to authenticated;
create policy publish_job_owner_read on public.connect_calendar_publish_jobs for select to authenticated using(owner_id=(select auth.uid()));
create policy publish_job_cancel on public.connect_calendar_publish_jobs for delete to authenticated using(owner_id=(select auth.uid()) and status='queued');
create policy publish_job_paid_create on public.connect_calendar_publish_jobs for insert to authenticated with check(
 owner_id=(select auth.uid()) and publish_at>now()
 and exists(select 1 from public.artist_verification_payments p where p.user_id=connect_calendar_publish_jobs.owner_id and p.status='paid')
 and (
 (target_kind='release' and exists(select 1 from public.frog_releases r where r.owner_id=connect_calendar_publish_jobs.owner_id and r.id::text=target_id and r.updated_at=expected_updated_at))
 or (target_kind='promotion' and exists(select 1 from public.frog_promos r where r.owner_id=connect_calendar_publish_jobs.owner_id and r.owner_id::text=target_id and r.updated_at=expected_updated_at))
 ));
-- Invoker worker, only DB admin / cron owner may call. No frontend execute.
create function connect_calendar_private.run_publish_jobs()
returns void language plpgsql security invoker set search_path='' as $$
declare j public.connect_calendar_publish_jobs%rowtype; n integer;
begin
 for j in select * from public.connect_calendar_publish_jobs where status='queued' and publish_at<=now() order by publish_at limit 50 for update skip locked loop
  begin
   if not exists(select 1 from public.artist_verification_payments p where p.user_id=j.owner_id and p.status='paid') then
    update public.connect_calendar_publish_jobs set status='blocked',result='Paid access no longer verified' where id=j.id; continue;
   end if;
   if j.publish and not exists(select 1 from public.artist_pages a where a.user_id=j.owner_id and a.published=true and a.approved_at is not null) then
    update public.connect_calendar_publish_jobs set status='blocked',result='Artist page not approved and published' where id=j.id; continue;
   end if;
   if j.target_kind='release' then
    update public.frog_releases set is_published=j.publish,updated_at=now()
    where owner_id=j.owner_id and id::text=j.target_id and updated_at=j.expected_updated_at
    and (not j.publish or artwork_media_id is null or exists(select 1 from public.artist_media_submissions m where m.id=frog_releases.artwork_media_id and m.user_id=j.owner_id and m.status='approved' and m.rights_confirmed and m.rules_accepted));
   else
    update public.frog_promos set is_published=j.publish,updated_at=now()
    where owner_id=j.owner_id and owner_id::text=j.target_id and updated_at=j.expected_updated_at
    and (not j.publish or artwork_media_id is null or exists(select 1 from public.artist_media_submissions m where m.id=frog_promos.artwork_media_id and m.user_id=j.owner_id and m.status='approved' and m.rights_confirmed and m.rules_accepted));
   end if;
   get diagnostics n=row_count;
   update public.connect_calendar_publish_jobs set status=case when n=1 then 'done' else 'blocked' end,result=case when n=1 then 'Applied' else 'Draft changed, removed or approval missing; review again' end where id=j.id;
  exception when others then
   update public.connect_calendar_publish_jobs set status='blocked',result='Publishing failed; review required' where id=j.id;
  end;
 end loop;
end $$;
revoke all on function connect_calendar_private.run_publish_jobs() from public,anon,authenticated;
commit;
-- AFTER tests and confirmation of existing editorial approval invariants:
-- Enable pg_cron in Connect if needed, then as privileged job owner:
-- select cron.schedule('connect-calendar-publish','* * * * *','select connect_calendar_private.run_publish_jobs()');
