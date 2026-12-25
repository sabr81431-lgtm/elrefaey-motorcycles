-- ============================================================================
-- Al-Refaey Motorcycles Platform — Migration 003: Storage Bucket & RLS
-- Protects Supabase Free Tier (1 GB storage): max 5 MB per image, images only.
-- Videos should use YouTube/TikTok embeds via listing_media (media_type='video_url').
-- ============================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'listing-media',
  'listing-media',
  true,
  5242880, -- 5 MB max per image
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update set
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Anyone can view listing images
drop policy if exists "listing_media_public_read" on storage.objects;
create policy "listing_media_public_read" on storage.objects
  for select using (bucket_id = 'listing-media');

-- Authenticated users can upload ONLY inside their own folder: {auth.uid()}/...
drop policy if exists "listing_media_auth_upload_own" on storage.objects;
create policy "listing_media_auth_upload_own" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'listing-media'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- Owners or staff with listings.update/delete can update/delete their files
drop policy if exists "listing_media_owner_update" on storage.objects;
create policy "listing_media_owner_update" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'listing-media'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.has_permission('listings.update')
      or public.is_super_admin()
    )
  );

drop policy if exists "listing_media_owner_delete" on storage.objects;
create policy "listing_media_owner_delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'listing-media'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.has_permission('listings.delete')
      or public.is_super_admin()
    )
  );
