create extension if not exists "pgcrypto";

create schema if not exists app_private;

create type public.user_role as enum (
  'admin',
  'reader'
);

create type public.post_type as enum (
  'travel',
  'essay',
  'journal',
  'moment'
);

create type public.post_visibility as enum (
  'public',
  'friends',
  'private'
);

create type public.post_status as enum (
  'draft',
  'published',
  'archived'
);

create type public.access_request_scope as enum (
  'all_friends',
  'single_post'
);

create type public.access_request_status as enum (
  'pending',
  'approved',
  'rejected'
);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  display_name text,
  avatar_url text,
  role public.user_role not null default 'reader',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger profiles_set_updated_at
before update on public.profiles
for each row
execute function public.set_updated_at();

create table public.posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  type public.post_type not null,
  title text not null,
  slug text not null,
  excerpt text,
  content jsonb not null default '[]'::jsonb,
  visibility public.post_visibility not null default 'public',
  status public.post_status not null default 'draft',
  location_text text,
  travel_start_date date,
  travel_end_date date,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint posts_slug_unique unique (slug),

  constraint posts_travel_dates_only_for_travel check (
    type = 'travel'
    or (
      travel_start_date is null
      and travel_end_date is null
    )
  ),

  constraint posts_publish_requires_published_at check (
    status <> 'published'
    or published_at is not null
  )
);

create trigger posts_set_updated_at
before update on public.posts
for each row
execute function public.set_updated_at();

create table public.media_assets (
  id uuid primary key default gen_random_uuid(),
  uploader_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid references public.posts(id) on delete set null,
  bucket text not null,
  path text not null,
  public_url text,
  alt text,
  caption text,
  featured boolean not null default false,
  visibility public.post_visibility not null default 'public',
  width int,
  height int,
  size_bytes int,
  created_at timestamptz not null default now(),

  constraint media_assets_bucket_path_unique unique (bucket, path),

  constraint media_assets_bucket_allowed check (
    bucket in ('public-media', 'private-media')
  ),

  constraint media_assets_dimensions_positive check (
    (width is null or width > 0)
    and
    (height is null or height > 0)
  ),

  constraint media_assets_size_positive check (
    size_bytes is null or size_bytes > 0
  ),

  constraint media_assets_private_bucket_not_public check (
    bucket <> 'private-media'
    or visibility <> 'public'
  )
);

create table public.access_requests (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references public.profiles(id) on delete cascade,
  scope public.access_request_scope not null,
  post_id uuid references public.posts(id) on delete cascade,
  message text,
  status public.access_request_status not null default 'pending',
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),

  constraint access_requests_single_post_requires_post check (
    (
      scope = 'single_post'
      and post_id is not null
    )
    or
    (
      scope = 'all_friends'
      and post_id is null
    )
  ),

  constraint access_requests_review_consistency check (
    (
      status = 'pending'
      and reviewed_by is null
      and reviewed_at is null
    )
    or
    (
      status in ('approved', 'rejected')
      and reviewed_by is not null
      and reviewed_at is not null
    )
  )
);

create table public.friend_permissions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  granted_by uuid not null references public.profiles(id) on delete restrict,
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,

  constraint friend_permissions_no_self_grant check (
    user_id <> granted_by
  )
);

create table public.post_permissions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  granted_by uuid not null references public.profiles(id) on delete restrict,
  granted_at timestamptz not null default now(),

  constraint post_permissions_unique unique (user_id, post_id),

  constraint post_permissions_no_self_grant check (
    user_id <> granted_by
  )
);

create table public.site_settings (
  key text primary key,
  value jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create trigger site_settings_set_updated_at
before update on public.site_settings
for each row
execute function public.set_updated_at();

create index posts_author_id_idx on public.posts(author_id);
create index posts_type_idx on public.posts(type);
create index posts_status_idx on public.posts(status);
create index posts_visibility_idx on public.posts(visibility);
create index posts_published_at_idx on public.posts(published_at desc);
create index posts_type_status_visibility_idx on public.posts(type, status, visibility);

create index media_assets_uploader_id_idx on public.media_assets(uploader_id);
create index media_assets_post_id_idx on public.media_assets(post_id);
create index media_assets_featured_idx on public.media_assets(featured);
create index media_assets_visibility_idx on public.media_assets(visibility);
create index media_assets_bucket_path_idx on public.media_assets(bucket, path);

create index access_requests_status_idx on public.access_requests(status);
create index access_requests_requester_id_idx on public.access_requests(requester_id);
create index access_requests_post_id_idx on public.access_requests(post_id);

create unique index access_requests_unique_pending_single_post
on public.access_requests (requester_id, post_id)
where status = 'pending' and scope = 'single_post';

create unique index access_requests_unique_pending_all_friends
on public.access_requests (requester_id)
where status = 'pending' and scope = 'all_friends';

create index post_permissions_user_post_idx on public.post_permissions(user_id, post_id);
create index post_permissions_post_id_idx on public.post_permissions(post_id);
create index friend_permissions_user_id_idx on public.friend_permissions(user_id);

create unique index friend_permissions_one_active_per_user
on public.friend_permissions (user_id)
where revoked_at is null;

create or replace function app_private.is_admin()
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and role = 'admin'
  );
$$;

create or replace function app_private.has_friend_permission(user_uuid uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.friend_permissions
    where user_id = user_uuid
      and revoked_at is null
  );
$$;

create or replace function app_private.has_post_permission(user_uuid uuid, post_uuid uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.post_permissions
    where user_id = user_uuid
      and post_id = post_uuid
  );
$$;

create or replace function app_private.can_read_post(post_row public.posts)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select
    app_private.is_admin()
    or (
      post_row.status = 'published'
      and post_row.visibility = 'public'
    )
    or (
      auth.uid() is not null
      and post_row.status = 'published'
      and post_row.visibility = 'friends'
      and (
        app_private.has_friend_permission(auth.uid())
        or app_private.has_post_permission(auth.uid(), post_row.id)
      )
    );
$$;

revoke all on schema app_private from public;
revoke all on all functions in schema app_private from public;
grant usage on schema app_private to anon, authenticated;
grant execute on function app_private.is_admin() to anon, authenticated;
grant execute on function app_private.has_friend_permission(uuid) to authenticated;
grant execute on function app_private.has_post_permission(uuid, uuid) to authenticated;
grant execute on function app_private.can_read_post(public.posts) to anon, authenticated;

alter table public.profiles enable row level security;
alter table public.posts enable row level security;
alter table public.media_assets enable row level security;
alter table public.access_requests enable row level security;
alter table public.friend_permissions enable row level security;
alter table public.post_permissions enable row level security;
alter table public.site_settings enable row level security;

create policy "profiles_select_self_or_admin"
on public.profiles
for select
to authenticated
using (
  id = (select auth.uid())
  or app_private.is_admin()
);

create policy "profiles_insert_self"
on public.profiles
for insert
to authenticated
with check (
  id = (select auth.uid())
  and role = 'reader'
);

create policy "profiles_update_self_basic"
on public.profiles
for update
to authenticated
using (
  id = (select auth.uid())
)
with check (
  id = (select auth.uid())
  and role = 'reader'
);

create policy "profiles_admin_all"
on public.profiles
for all
to authenticated
using (
  app_private.is_admin()
)
with check (
  app_private.is_admin()
);

create policy "posts_select_by_visibility"
on public.posts
for select
to anon, authenticated
using (
  app_private.can_read_post(posts)
);

create policy "posts_admin_insert"
on public.posts
for insert
to authenticated
with check (
  app_private.is_admin()
);

create policy "posts_admin_update"
on public.posts
for update
to authenticated
using (
  app_private.is_admin()
)
with check (
  app_private.is_admin()
);

create policy "posts_admin_delete"
on public.posts
for delete
to authenticated
using (
  app_private.is_admin()
);

create policy "media_assets_select_public"
on public.media_assets
for select
to anon, authenticated
using (
  visibility = 'public'
);

create policy "media_assets_select_friends"
on public.media_assets
for select
to authenticated
using (
  visibility = 'friends'
  and (
    app_private.is_admin()
    or app_private.has_friend_permission((select auth.uid()))
    or (
      post_id is not null
      and app_private.has_post_permission((select auth.uid()), post_id)
    )
  )
);

create policy "media_assets_select_private_admin"
on public.media_assets
for select
to authenticated
using (
  visibility = 'private'
  and app_private.is_admin()
);

create policy "media_assets_admin_insert"
on public.media_assets
for insert
to authenticated
with check (
  app_private.is_admin()
);

create policy "media_assets_admin_update"
on public.media_assets
for update
to authenticated
using (
  app_private.is_admin()
)
with check (
  app_private.is_admin()
);

create policy "media_assets_admin_delete"
on public.media_assets
for delete
to authenticated
using (
  app_private.is_admin()
);

create policy "access_requests_select_own_or_admin"
on public.access_requests
for select
to authenticated
using (
  requester_id = (select auth.uid())
  or app_private.is_admin()
);

create policy "access_requests_insert_own"
on public.access_requests
for insert
to authenticated
with check (
  requester_id = (select auth.uid())
  and status = 'pending'
  and reviewed_by is null
  and reviewed_at is null
);

create policy "access_requests_admin_update"
on public.access_requests
for update
to authenticated
using (
  app_private.is_admin()
)
with check (
  app_private.is_admin()
);

create policy "access_requests_admin_delete"
on public.access_requests
for delete
to authenticated
using (
  app_private.is_admin()
);

create policy "friend_permissions_select_own_or_admin"
on public.friend_permissions
for select
to authenticated
using (
  user_id = (select auth.uid())
  or app_private.is_admin()
);

create policy "friend_permissions_admin_insert"
on public.friend_permissions
for insert
to authenticated
with check (
  app_private.is_admin()
);

create policy "friend_permissions_admin_update"
on public.friend_permissions
for update
to authenticated
using (
  app_private.is_admin()
)
with check (
  app_private.is_admin()
);

create policy "friend_permissions_admin_delete"
on public.friend_permissions
for delete
to authenticated
using (
  app_private.is_admin()
);

create policy "post_permissions_select_own_or_admin"
on public.post_permissions
for select
to authenticated
using (
  user_id = (select auth.uid())
  or app_private.is_admin()
);

create policy "post_permissions_admin_insert"
on public.post_permissions
for insert
to authenticated
with check (
  app_private.is_admin()
);

create policy "post_permissions_admin_update"
on public.post_permissions
for update
to authenticated
using (
  app_private.is_admin()
)
with check (
  app_private.is_admin()
);

create policy "post_permissions_admin_delete"
on public.post_permissions
for delete
to authenticated
using (
  app_private.is_admin()
);

create policy "site_settings_select_all"
on public.site_settings
for select
to anon, authenticated
using (
  true
);

create policy "site_settings_admin_insert"
on public.site_settings
for insert
to authenticated
with check (
  app_private.is_admin()
);

create policy "site_settings_admin_update"
on public.site_settings
for update
to authenticated
using (
  app_private.is_admin()
)
with check (
  app_private.is_admin()
);

create policy "site_settings_admin_delete"
on public.site_settings
for delete
to authenticated
using (
  app_private.is_admin()
);

grant usage on schema public to anon, authenticated;
grant usage on type public.user_role to anon, authenticated;
grant usage on type public.post_type to anon, authenticated;
grant usage on type public.post_visibility to anon, authenticated;
grant usage on type public.post_status to anon, authenticated;
grant usage on type public.access_request_scope to anon, authenticated;
grant usage on type public.access_request_status to anon, authenticated;
grant select on public.posts to anon, authenticated;
grant select on public.media_assets to anon, authenticated;
grant select on public.site_settings to anon, authenticated;
grant select, insert, update, delete on public.profiles to authenticated;
grant select, insert, update, delete on public.access_requests to authenticated;
grant select on public.friend_permissions to authenticated;
grant select on public.post_permissions to authenticated;
grant insert, update, delete on public.posts to authenticated;
grant insert, update, delete on public.media_assets to authenticated;
grant insert, update, delete on public.friend_permissions to authenticated;
grant insert, update, delete on public.post_permissions to authenticated;
grant insert, update, delete on public.site_settings to authenticated;

insert into public.site_settings (key, value)
values
(
  'home',
  '{
    "site_title": "理哩的个人空间",
    "site_subtitle": "一些生活切片，一些远方的风，一些慢慢长大的自己。"
  }'::jsonb
)
on conflict (key) do nothing;

insert into storage.buckets (id, name, public)
values
  ('public-media', 'public-media', true),
  ('private-media', 'private-media', false)
on conflict (id) do nothing;

create policy "public_media_select_all"
on storage.objects
for select
to anon, authenticated
using (
  bucket_id = 'public-media'
);

create policy "public_media_admin_insert"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'public-media'
  and app_private.is_admin()
);

create policy "public_media_admin_update"
on storage.objects
for update
to authenticated
using (
  bucket_id = 'public-media'
  and app_private.is_admin()
)
with check (
  bucket_id = 'public-media'
  and app_private.is_admin()
);

create policy "public_media_admin_delete"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'public-media'
  and app_private.is_admin()
);

create policy "private_media_admin_select"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'private-media'
  and app_private.is_admin()
);

create policy "private_media_authorized_select"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'private-media'
  and exists (
    select 1
    from public.media_assets m
    left join public.posts p on p.id = m.post_id
    where m.bucket = storage.objects.bucket_id
      and m.path = storage.objects.name
      and m.visibility = 'friends'
      and (
        app_private.has_friend_permission((select auth.uid()))
        or (
          m.post_id is not null
          and app_private.has_post_permission((select auth.uid()), m.post_id)
        )
        or (
          p.id is not null
          and app_private.can_read_post(p)
        )
      )
  )
);

create policy "private_media_admin_insert"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'private-media'
  and app_private.is_admin()
);

create policy "private_media_admin_update"
on storage.objects
for update
to authenticated
using (
  bucket_id = 'private-media'
  and app_private.is_admin()
)
with check (
  bucket_id = 'private-media'
  and app_private.is_admin()
);

create policy "private_media_admin_delete"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'private-media'
  and app_private.is_admin()
);
