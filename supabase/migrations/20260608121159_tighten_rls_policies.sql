drop policy if exists "public_media_select_all" on storage.objects;

drop policy if exists "profiles_admin_all" on public.profiles;
drop policy if exists "profiles_insert_self" on public.profiles;
drop policy if exists "profiles_update_self_basic" on public.profiles;

create policy "profiles_insert_self_or_admin"
on public.profiles
for insert
to authenticated
with check (
  (
    id = (select auth.uid())
    and role = 'reader'
  )
  or app_private.is_admin()
);

create policy "profiles_update_self_or_admin"
on public.profiles
for update
to authenticated
using (
  id = (select auth.uid())
  or app_private.is_admin()
)
with check (
  (
    id = (select auth.uid())
    and role = 'reader'
  )
  or app_private.is_admin()
);

create policy "profiles_admin_delete"
on public.profiles
for delete
to authenticated
using (
  app_private.is_admin()
);

drop policy if exists "media_assets_select_public" on public.media_assets;
drop policy if exists "media_assets_select_friends" on public.media_assets;
drop policy if exists "media_assets_select_private_admin" on public.media_assets;

create policy "media_assets_select_by_visibility"
on public.media_assets
for select
to anon, authenticated
using (
  visibility = 'public'
  or app_private.is_admin()
  or (
    visibility = 'friends'
    and (select auth.uid()) is not null
    and (
      app_private.has_friend_permission((select auth.uid()))
      or (
        post_id is not null
        and app_private.has_post_permission((select auth.uid()), post_id)
      )
    )
  )
);
