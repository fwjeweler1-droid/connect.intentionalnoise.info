-- Proposed additive migration. Apply only after review and staging RLS tests.
begin;
create table public.artist_radio_tracks (
 media_id uuid primary key references public.artist_media_submissions(id) on delete cascade,
 user_id uuid not null references public.artist_pages(user_id) on delete cascade default auth.uid(),
 category text not null check (category in ('human','ai','collaboration')),
 enabled boolean not null default false,
 rights_confirmed boolean not null default false,
 download_url text check (download_url is null or (length(download_url)<=2048 and download_url ~ '^https://[^[:space:]]+$')),
 purchase_url text check (purchase_url is null or (length(purchase_url)<=2048 and purchase_url ~ '^https://[^[:space:]]+$')),
 check (not enabled or rights_confirmed)
);
alter table public.artist_radio_tracks enable row level security;
revoke all on public.artist_radio_tracks from public,anon,authenticated;
grant select on public.artist_radio_tracks to anon,authenticated;
grant insert,update,delete on public.artist_radio_tracks to authenticated;
create policy radio_owner_read on public.artist_radio_tracks for select to authenticated using (user_id=(select auth.uid()));
create policy radio_public_read on public.artist_radio_tracks for select to anon,authenticated using (
 enabled and rights_confirmed
 and exists(select 1 from public.artist_pages p where p.user_id=artist_radio_tracks.user_id and p.published and p.approved_at is not null)
 and exists(select 1 from public.artist_media_submissions m where m.id=artist_radio_tracks.media_id and m.user_id=artist_radio_tracks.user_id and m.kind='track' and m.status='approved' and m.rights_confirmed and m.rules_accepted)
);
create policy radio_owner_insert on public.artist_radio_tracks for insert to authenticated with check (
 user_id=(select auth.uid()) and exists(select 1 from public.artist_media_submissions m where m.id=media_id and m.user_id=(select auth.uid()) and m.kind='track')
);
create policy radio_owner_update on public.artist_radio_tracks for update to authenticated using (user_id=(select auth.uid())) with check (
 user_id=(select auth.uid()) and exists(select 1 from public.artist_media_submissions m where m.id=media_id and m.user_id=(select auth.uid()) and m.kind='track')
);
create policy radio_owner_delete on public.artist_radio_tracks for delete to authenticated using (user_id=(select auth.uid()));
-- Prevent a replacement of a previously approved audio source from inheriting consent.
-- Invoker context is the media owner (or administrator); only the associated radio row is removed.
create function public.radio_reset_on_media_change() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if (old.user_id,old.kind,old.source_type,old.storage_path,old.external_url,old.public_url) is distinct from (new.user_id,new.kind,new.source_type,new.storage_path,new.external_url,new.public_url) then
  delete from public.artist_radio_tracks where media_id=old.id;
 end if;
 return new;
end;
$$;
revoke execute on function public.radio_reset_on_media_change() from public,anon,authenticated;
create trigger radio_reset_on_media_change after update on public.artist_media_submissions for each row execute function public.radio_reset_on_media_change();
create view public.radio_catalog with (security_invoker=true) as
 select r.media_id,r.category,r.download_url,r.purchase_url,m.title,m.source_type,m.storage_path,m.external_url,m.public_url,p.user_id,p.slug,p.display_name,p.logo_url
 from public.artist_radio_tracks r join public.artist_media_submissions m on m.id=r.media_id and m.user_id=r.user_id
 join public.artist_pages p on p.user_id=r.user_id
 where r.enabled and r.rights_confirmed and p.published and p.approved_at is not null
 and m.kind='track' and m.status='approved' and m.rights_confirmed and m.rules_accepted;
revoke all on public.radio_catalog from public,anon,authenticated;
grant select on public.radio_catalog to anon,authenticated;
commit;
