-- ============================================================================
-- Al-Refaey Motorcycles Platform — Migration 002: Marketplace, CMS & Comms
-- Strict RLS on EVERY table + complete dealer data isolation.
-- ============================================================================

create table if not exists public.governorates (
  id smallserial primary key,
  name_ar text not null unique,
  slug text not null unique
);

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  name_ar text not null,
  slug text not null unique,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table if not exists public.dealers (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  slug text not null unique,
  logo_url text,
  cover_url text,
  address text,
  governorate_id smallint references public.governorates(id),
  latitude double precision,
  longitude double precision,
  phones text[] not null default '{}',
  whatsapp text,
  description text,
  is_verified boolean not null default false,
  is_active boolean not null default true,
  subscription_status text not null default 'free' check (subscription_status in ('free','active','expired','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_dealers_owner on public.dealers(owner_user_id);

create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references auth.users(id) on delete cascade,
  dealer_id uuid references public.dealers(id) on delete set null,
  category_id uuid references public.categories(id) on delete set null,
  -- All 16+ required motorcycle fields:
  manufacturer text not null default '',
  brand text not null default '',
  model text not null,
  year smallint,
  engine_cc integer,
  condition text not null check (condition in ('new','kasr_zero','used')),
  motor_type text,
  engine_status text,
  fuel_type text not null default 'بنزين',
  color text,
  price numeric(12,2),
  discount_price numeric(12,2),
  negotiable boolean not null default false,
  governorate_id smallint references public.governorates(id),
  area text,
  papers_details text,
  description text,
  contact_phone text,
  contact_whatsapp text,
  -- Publishing & moderation lifecycle:
  status text not null default 'pending' check (status in ('draft','pending','published','paused','sold','rejected')),
  rejection_reason text,
  featured boolean not null default false,
  expires_at timestamptz,
  views_count integer not null default 0,
  custom_fields jsonb not null default '{}'::jsonb, -- Future extensible fields
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_listings_status on public.listings(status);
create index if not exists idx_listings_seller on public.listings(seller_id);
create index if not exists idx_listings_dealer on public.listings(dealer_id);
create index if not exists idx_listings_gov on public.listings(governorate_id);
create index if not exists idx_listings_price on public.listings(price);

create table if not exists public.listing_media (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  media_type text not null default 'image' check (media_type in ('image','video_url')),
  url text not null,
  storage_path text,
  sort_order integer not null default 0,
  is_primary boolean not null default false,
  alt_text text default '',
  created_at timestamptz not null default now()
);
create index if not exists idx_listing_media_listing on public.listing_media(listing_id);

-- CMS & Dynamic Site Control
create table if not exists public.site_settings (
  key text primary key,
  value jsonb not null default '{}'::jsonb,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.cms_pages (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  title text not null,
  seo_title text,
  seo_description text,
  seo_keywords text,
  og_image_url text,
  status text not null default 'draft' check (status in ('draft','published','scheduled','hidden')),
  publish_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.cms_sections (
  id uuid primary key default gen_random_uuid(),
  page_id uuid not null references public.cms_pages(id) on delete cascade,
  section_type text not null,
  title text default '',
  content jsonb not null default '{}'::jsonb,
  sort_order integer not null default 0,
  is_visible boolean not null default true,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

-- Engagement, Reviews, Reports, Inquiries, Notifications
create table if not exists public.favorites (
  user_id uuid not null references auth.users(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);

create table if not exists public.inquiries (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid references public.listings(id) on delete set null,
  seller_id uuid references auth.users(id) on delete set null,
  sender_user_id uuid references auth.users(id) on delete set null,
  sender_name text not null,
  sender_phone text not null,
  message text not null,
  status text not null default 'new' check (status in ('new','replied','closed')),
  created_at timestamptz not null default now()
);

create table if not exists public.reviews (
  id uuid primary key default gen_random_uuid(),
  dealer_id uuid not null references public.dealers(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  rating smallint not null check (rating between 1 and 5),
  comment text default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_at timestamptz not null default now()
);

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid references public.listings(id) on delete set null,
  reporter_id uuid references auth.users(id) on delete set null,
  reason text not null,
  details text default '',
  status text not null default 'open' check (status in ('open','reviewing','resolved','dismissed')),
  created_at timestamptz not null default now()
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  body text default '',
  link text,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

-- Update & audit triggers
drop trigger if exists trg_dealers_updated on public.dealers;
create trigger trg_dealers_updated before update on public.dealers for each row execute function public.set_updated_at();

drop trigger if exists trg_listings_updated on public.listings;
create trigger trg_listings_updated before update on public.listings for each row execute function public.set_updated_at();

drop trigger if exists trg_audit_dealers on public.dealers;
create trigger trg_audit_dealers after insert or update or delete on public.dealers for each row execute function public.audit_trigger_fn();

drop trigger if exists trg_audit_listings on public.listings;
create trigger trg_audit_listings after insert or update or delete on public.listings for each row execute function public.audit_trigger_fn();

drop trigger if exists trg_audit_cms_pages on public.cms_pages;
create trigger trg_audit_cms_pages after insert or update or delete on public.cms_pages for each row execute function public.audit_trigger_fn();

drop trigger if exists trg_audit_settings on public.site_settings;
create trigger trg_audit_settings after insert or update or delete on public.site_settings for each row execute function public.audit_trigger_fn();

-- Prevent regular users/dealers from self-approving/featuring their own listings
create or replace function public.protect_listing_moderation_fields()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if not (public.has_permission('listings.approve') or public.has_permission('listings.publish')) then
    if tg_op = 'INSERT' then
      if new.status not in ('draft','pending') then
        new.status := 'pending';
      end if;
      new.featured := false;
    else
      if new.status in ('published','rejected') and new.status <> old.status then
        new.status := old.status;
      end if;
      new.featured := old.featured;
      new.rejection_reason := old.rejection_reason;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_listing on public.listings;
create trigger trg_protect_listing before insert or update on public.listings
  for each row execute function public.protect_listing_moderation_fields();

-- ============================================================================
-- ENABLE ROW-LEVEL SECURITY ON EVERY SINGLE TABLE
-- ============================================================================
alter table public.governorates enable row level security;
alter table public.categories enable row level security;
alter table public.dealers enable row level security;
alter table public.listings enable row level security;
alter table public.listing_media enable row level security;
alter table public.site_settings enable row level security;
alter table public.cms_pages enable row level security;
alter table public.cms_sections enable row level security;
alter table public.favorites enable row level security;
alter table public.inquiries enable row level security;
alter table public.reviews enable row level security;
alter table public.reports enable row level security;
alter table public.notifications enable row level security;

-- Reference tables
drop policy if exists "gov_public_read" on public.governorates;
create policy "gov_public_read" on public.governorates for select using (true);
drop policy if exists "gov_admin_write" on public.governorates;
create policy "gov_admin_write" on public.governorates for all using (public.is_super_admin()) with check (public.is_super_admin());

drop policy if exists "cat_public_read" on public.categories;
create policy "cat_public_read" on public.categories for select using (is_active = true or public.has_permission('listings.view'));
drop policy if exists "cat_admin_write" on public.categories;
create policy "cat_admin_write" on public.categories for all using (public.has_permission('listings.publish') or public.is_super_admin()) with check (public.has_permission('listings.publish') or public.is_super_admin());

-- Dealers (Strict isolation: a dealer can ONLY manage their own showroom!)
drop policy if exists "dealers_select" on public.dealers;
create policy "dealers_select" on public.dealers for select using (
  is_active = true or owner_user_id = auth.uid() or public.has_permission('dealers.view')
);
drop policy if exists "dealers_insert_own" on public.dealers;
create policy "dealers_insert_own" on public.dealers for insert with check (
  owner_user_id = auth.uid() or public.has_permission('dealers.manage')
);
drop policy if exists "dealers_update_own_or_admin" on public.dealers;
create policy "dealers_update_own_or_admin" on public.dealers for update using (
  owner_user_id = auth.uid() or public.has_permission('dealers.manage')
) with check (
  owner_user_id = auth.uid() or public.has_permission('dealers.manage')
);
drop policy if exists "dealers_delete_admin" on public.dealers;
create policy "dealers_delete_admin" on public.dealers for delete using (
  public.is_super_admin() or public.has_permission('dealers.manage')
);

-- Listings (Public sees ONLY published; sellers/dealers see ONLY their own; staff with perm see all)
drop policy if exists "listings_select" on public.listings;
create policy "listings_select" on public.listings for select using (
  status = 'published' or seller_id = auth.uid() or public.has_permission('listings.view')
);
drop policy if exists "listings_insert" on public.listings;
create policy "listings_insert" on public.listings for insert with check (
  seller_id = auth.uid() or public.has_permission('listings.create')
);
drop policy if exists "listings_update" on public.listings;
create policy "listings_update" on public.listings for update using (
  seller_id = auth.uid() or public.has_permission('listings.update') or public.has_permission('listings.approve') or public.has_permission('listings.publish')
) with check (
  seller_id = auth.uid() or public.has_permission('listings.update') or public.has_permission('listings.approve') or public.has_permission('listings.publish')
);
drop policy if exists "listings_delete" on public.listings;
create policy "listings_delete" on public.listings for delete using (
  seller_id = auth.uid() or public.has_permission('listings.delete') or public.is_super_admin()
);

-- Listing media
drop policy if exists "media_select" on public.listing_media;
create policy "media_select" on public.listing_media for select using (
  exists (select 1 from public.listings l where l.id = listing_id and (l.status = 'published' or l.seller_id = auth.uid() or public.has_permission('listings.view')))
);
drop policy if exists "media_write" on public.listing_media;
create policy "media_write" on public.listing_media for all using (
  exists (select 1 from public.listings l where l.id = listing_id and (l.seller_id = auth.uid() or public.has_permission('listings.update')))
) with check (
  exists (select 1 from public.listings l where l.id = listing_id and (l.seller_id = auth.uid() or public.has_permission('listings.update')))
);

-- CMS & Settings
drop policy if exists "settings_public_read" on public.site_settings;
create policy "settings_public_read" on public.site_settings for select using (true);
drop policy if exists "settings_admin_write" on public.site_settings;
create policy "settings_admin_write" on public.site_settings for all using (
  public.has_permission('settings.manage') or public.is_super_admin()
) with check (
  public.has_permission('settings.manage') or public.is_super_admin()
);

drop policy if exists "cms_pages_select" on public.cms_pages;
create policy "cms_pages_select" on public.cms_pages for select using (
  status = 'published' or public.has_permission('cms.view')
);
drop policy if exists "cms_pages_write" on public.cms_pages;
create policy "cms_pages_write" on public.cms_pages for all using (
  public.has_permission('cms.update') or public.has_permission('cms.publish')
) with check (
  public.has_permission('cms.update') or public.has_permission('cms.publish')
);

drop policy if exists "cms_sections_select" on public.cms_sections;
create policy "cms_sections_select" on public.cms_sections for select using (
  is_visible = true or public.has_permission('cms.view')
);
drop policy if exists "cms_sections_write" on public.cms_sections;
create policy "cms_sections_write" on public.cms_sections for all using (
  public.has_permission('cms.update') or public.has_permission('cms.publish')
) with check (
  public.has_permission('cms.update') or public.has_permission('cms.publish')
);

-- Favorites
drop policy if exists "favorites_own" on public.favorites;
create policy "favorites_own" on public.favorites for all using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Inquiries
drop policy if exists "inquiries_insert_any" on public.inquiries;
create policy "inquiries_insert_any" on public.inquiries for insert with check (true);
drop policy if exists "inquiries_select_parties_or_support" on public.inquiries;
create policy "inquiries_select_parties_or_support" on public.inquiries for select using (
  seller_id = auth.uid() or sender_user_id = auth.uid() or public.has_permission('inquiries.view')
);
drop policy if exists "inquiries_update_support" on public.inquiries;
create policy "inquiries_update_support" on public.inquiries for update using (
  seller_id = auth.uid() or public.has_permission('inquiries.manage')
);

-- Reviews & Reports
drop policy if exists "reviews_select" on public.reviews;
create policy "reviews_select" on public.reviews for select using (
  status = 'approved' or author_id = auth.uid() or public.has_permission('reviews.approve')
);
drop policy if exists "reviews_insert_auth" on public.reviews;
create policy "reviews_insert_auth" on public.reviews for insert with check (author_id = auth.uid() and status = 'pending');
drop policy if exists "reviews_moderate" on public.reviews;
create policy "reviews_moderate" on public.reviews for update using (public.has_permission('reviews.approve'));

drop policy if exists "reports_insert_auth" on public.reports;
create policy "reports_insert_auth" on public.reports for insert with check (reporter_id = auth.uid());
drop policy if exists "reports_select_mod" on public.reports;
create policy "reports_select_mod" on public.reports for select using (reporter_id = auth.uid() or public.has_permission('reviews.approve'));
drop policy if exists "reports_update_mod" on public.reports;
create policy "reports_update_mod" on public.reports for update using (public.has_permission('reviews.approve'));

-- Notifications
drop policy if exists "notifications_own" on public.notifications;
create policy "notifications_own" on public.notifications for all using (user_id = auth.uid()) with check (user_id = auth.uid());
