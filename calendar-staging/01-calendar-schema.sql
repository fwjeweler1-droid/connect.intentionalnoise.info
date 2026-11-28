-- STAGED ONLY. Verify schema and payment receipt semantics on Connect project xyudcdgjyormlokwhfoi before applying.
begin;
create table public.connect_calendar_entries (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
 day date not null,
 kind text not null check (kind in ('available','unavailable','pending','booked','release','content','promotion','private')),
 title text not null default '' check (char_length(title)<=160),
 public_dot boolean not null default false,
 check (kind <> 'private' or not public_dot)
);
create index connect_calendar_owner_day on public.connect_calendar_entries(owner_id,day);
alter table public.connect_calendar_entries enable row level security;
revoke all on public.connect_calendar_entries from public,anon,authenticated;
grant select,insert,update,delete on public.connect_calendar_entries to authenticated;
create policy calendar_owner_read on public.connect_calendar_entries for select to authenticated using (owner_id=(select auth.uid()));
create policy calendar_paid_insert on public.connect_calendar_entries for insert to authenticated with check (
 owner_id=(select auth.uid()) and exists(select 1 from public.artist_verification_payments p where p.user_id=connect_calendar_entries.owner_id and p.status='paid'));
create policy calendar_paid_update on public.connect_calendar_entries for update to authenticated using (
 owner_id=(select auth.uid()) and exists(select 1 from public.artist_verification_payments p where p.user_id=connect_calendar_entries.owner_id and p.status='paid'))
 with check (owner_id=(select auth.uid()) and exists(select 1 from public.artist_verification_payments p where p.user_id=connect_calendar_entries.owner_id and p.status='paid'));
create policy calendar_owner_delete on public.connect_calendar_entries for delete to authenticated using (owner_id=(select auth.uid()));

-- Public projection: only distinct dates, never event kinds, titles, counts, or owner records.
-- Explicit opt-in, paid receipt and approved public artist page required.
create schema if not exists connect_calendar_private;
revoke all on schema connect_calendar_private from public,anon,authenticated;
grant usage on schema connect_calendar_private to anon,authenticated;
create function connect_calendar_private.public_days(p_slug text,p_from date,p_to date)
returns table(day date) language sql stable security definer set search_path='' as $$
 select distinct e.day from public.connect_calendar_entries e
 join public.artist_pages a on a.user_id=e.owner_id
 where a.slug=p_slug and a.published=true and a.approved_at is not null
 and e.public_dot and e.kind<>'private' and e.day>=p_from and e.day<p_to
 and p_to>p_from and p_to-p_from<=62
 and exists(select 1 from public.artist_verification_payments p where p.user_id=e.owner_id and p.status='paid')
 order by e.day
$$;
revoke all on function connect_calendar_private.public_days(text,date,date) from public;
grant execute on function connect_calendar_private.public_days(text,date,date) to anon,authenticated;
create function public.connect_calendar_public_days(p_slug text,p_from date,p_to date)
returns table(day date) language sql stable security invoker set search_path='' as $$
 select * from connect_calendar_private.public_days(p_slug,p_from,p_to)
$$;
revoke all on function public.connect_calendar_public_days(text,date,date) from public;
grant execute on function public.connect_calendar_public_days(text,date,date) to anon,authenticated;
-- Inquiry eligibility returns only whether the owner explicitly marked the day available
-- and has no booked/unavailable/private conflict. Never returns event details.
create function connect_calendar_private.can_request(p_artist uuid,p_day date)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and p_day>=current_date and
 exists(select 1 from public.artist_pages a where a.user_id=p_artist and a.published=true and a.approved_at is not null)
 and exists(select 1 from public.artist_verification_payments p where p.user_id=p_artist and p.status='paid')
 and exists(select 1 from public.connect_calendar_entries e where e.owner_id=p_artist and e.day=p_day and e.kind='available' and e.public_dot)
 and not exists(select 1 from public.connect_calendar_entries e where e.owner_id=p_artist and e.day=p_day and e.kind in ('booked','unavailable','private'))
$$;
revoke all on function connect_calendar_private.can_request(uuid,date) from public,anon;
grant execute on function connect_calendar_private.can_request(uuid,date) to authenticated;
create function public.connect_calendar_can_request(p_artist uuid,p_day date)
returns boolean language sql stable security invoker set search_path='' as $$
 select connect_calendar_private.can_request(p_artist,p_day)
$$;
revoke all on function public.connect_calendar_can_request(uuid,date) from public,anon;
grant execute on function public.connect_calendar_can_request(uuid,date) to authenticated;
commit;
