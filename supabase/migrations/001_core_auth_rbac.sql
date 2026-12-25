-- ============================================================================
-- Al-Refaey Motorcycles Platform — Migration 001: Core Auth, RBAC & Audit
-- Safe, idempotent PostgreSQL + Supabase RLS schema
-- NO passwords, NO service_role keys, NO extra admin accounts created here.
-- ============================================================================

create extension if not exists pgcrypto;

-- ----------------------------------------------------------------------------
-- 1. PROFILES (1:1 with auth.users)
-- ----------------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  phone text,
  email text,
  governorate text,
  account_type text not null default 'user' check (account_type in ('user','dealer','staff')),
  is_verified boolean not null default false,
  is_active boolean not null default true,
  is_banned boolean not null default false,
  ban_reason text,
  avatar_url text,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- 2. DYNAMIC RBAC TABLES (9 core roles + unlimited custom roles)
-- ----------------------------------------------------------------------------
create table if not exists public.roles (
  id uuid primary key default gen_random_uuid(),
  key text not null unique check (key ~ '^[a-z0-9_]+$'),
  name_ar text not null,
  description_ar text default '',
  is_system boolean not null default false,
  is_staff_role boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.permissions (
  id uuid primary key default gen_random_uuid(),
  key text not null unique, -- e.g. 'listings.publish'
  module text not null,
  action text not null check (action in ('view','create','update','delete','publish','approve','manage')),
  name_ar text not null
);

create table if not exists public.role_permissions (
  role_id uuid not null references public.roles(id) on delete cascade,
  permission_id uuid not null references public.permissions(id) on delete cascade,
  primary key (role_id, permission_id)
);

create table if not exists public.user_roles (
  user_id uuid not null references auth.users(id) on delete cascade,
  role_id uuid not null references public.roles(id) on delete cascade,
  assigned_by uuid references auth.users(id) on delete set null,
  assigned_at timestamptz not null default now(),
  primary key (user_id, role_id)
);

create index if not exists idx_user_roles_user on public.user_roles(user_id);
create index if not exists idx_user_roles_role on public.user_roles(role_id);

-- ----------------------------------------------------------------------------
-- 3. SECURITY & COMPLIANCE TABLES (Login attempts, Audit logs, Backups log)
-- ----------------------------------------------------------------------------
create table if not exists public.login_attempts (
  id bigint generated always as identity primary key,
  email text,
  user_id uuid references auth.users(id) on delete set null,
  succeeded boolean not null default false,
  reason text,
  user_agent text,
  created_at timestamptz not null default now()
);
create index if not exists idx_login_attempts_created on public.login_attempts(created_at desc);

create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id) on delete set null,
  action text not null,
  table_name text not null,
  record_id text,
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_audit_logs_created on public.audit_logs(created_at desc);
create index if not exists idx_audit_logs_table on public.audit_logs(table_name);

create table if not exists public.backups_log (
  id uuid primary key default gen_random_uuid(),
  created_by uuid references auth.users(id) on delete set null,
  backup_type text not null default 'json_export' check (backup_type in ('json_export','sql_dump','restore')),
  tables_included text[] not null default '{}',
  row_count integer not null default 0,
  notes text,
  created_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- 4. SECURITY DEFINER HELPERS (Safe search_path, DB-enforced authorization)
-- ----------------------------------------------------------------------------
create or replace function public.is_super_admin(p_uid uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, auth
as $$
  select exists (
    select 1
    from public.user_roles ur
    join public.roles r on r.id = ur.role_id
    where ur.user_id = p_uid
      and r.key = 'super_admin'
  );
$$;

create or replace function public.has_permission(p_perm_key text, p_uid uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, auth
as $$
  select
    case
      when p_uid is null then false
      when public.is_super_admin(p_uid) then true
      else exists (
        select 1
        from public.user_roles ur
        join public.role_permissions rp on rp.role_id = ur.role_id
        join public.permissions p on p.id = rp.permission_id
        join public.profiles pr on pr.id = ur.user_id
        where ur.user_id = p_uid
          and pr.is_active = true
          and pr.is_banned = false
          and p.key = p_perm_key
      )
    end;
$$;

create or replace function public.is_staff(p_uid uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, auth
as $$
  select exists (
    select 1
    from public.user_roles ur
    join public.roles r on r.id = ur.role_id
    join public.profiles pr on pr.id = ur.user_id
    where ur.user_id = p_uid
      and pr.is_active = true
      and pr.is_banned = false
      and r.is_staff_role = true
  );
$$;

-- Return the caller's own roles and permission keys cleanly for UI guards
create or replace function public.get_my_access()
returns jsonb
language sql
stable
security definer
set search_path = public, auth
as $$
  select jsonb_build_object(
    'user_id', auth.uid(),
    'is_super_admin', public.is_super_admin(auth.uid()),
    'is_staff', public.is_staff(auth.uid()),
    'roles', coalesce((
      select jsonb_agg(jsonb_build_object('key', r.key, 'name_ar', r.name_ar))
      from public.user_roles ur
      join public.roles r on r.id = ur.role_id
      where ur.user_id = auth.uid()
    ), '[]'::jsonb),
    'permissions', coalesce((
      select jsonb_agg(distinct p.key)
      from public.user_roles ur
      join public.role_permissions rp on rp.role_id = ur.role_id
      join public.permissions p on p.id = rp.permission_id
      where ur.user_id = auth.uid()
    ), '[]'::jsonb)
  );
$$;

-- Safe RPC to record login attempts without granting SELECT to anon
create or replace function public.log_login_attempt(
  p_email text,
  p_succeeded boolean,
  p_reason text default null,
  p_user_agent text default null
)
returns void
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  insert into public.login_attempts (email, user_id, succeeded, reason, user_agent)
  values (left(coalesce(p_email,''), 180), auth.uid(), p_succeeded, left(coalesce(p_reason,''), 240), left(coalesce(p_user_agent,''), 300));
end;
$$;
grant execute on function public.log_login_attempt(text, boolean, text, text) to anon, authenticated;

-- ----------------------------------------------------------------------------
-- 5. PROTECTION TRIGGERS (Auto-profile, Anti-escalation, Audit logging)
-- ----------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists trg_profiles_updated on public.profiles;
create trigger trg_profiles_updated
  before update on public.profiles
  for each row execute function public.set_updated_at();

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user_role_id uuid;
begin
  insert into public.profiles (id, full_name, email, phone)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    new.email,
    new.raw_user_meta_data->>'phone'
  )
  on conflict (id) do nothing;

  -- Every new signup strictly starts as a regular 'user' role ONLY.
  select id into v_user_role_id from public.roles where key = 'user' limit 1;
  if v_user_role_id is not null then
    insert into public.user_roles (user_id, role_id)
    values (new.id, v_user_role_id)
    on conflict do nothing;
  end if;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Prevent privilege escalation on profiles (users cannot verify/unban themselves)
create or replace function public.protect_profile_admin_fields()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if not public.has_permission('users.manage') then
    new.is_verified := old.is_verified;
    new.is_active := old.is_active;
    new.is_banned := old.is_banned;
    new.ban_reason := old.ban_reason;
    new.account_type := old.account_type;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_profile on public.profiles;
create trigger trg_protect_profile
  before update on public.profiles
  for each row execute function public.protect_profile_admin_fields();

-- Prevent removing/deleting the system super_admin role or the last Super Admin
create or replace function public.protect_super_admin_role()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_role_key text;
  v_count int;
begin
  if tg_op = 'DELETE' then
    select key into v_role_key from public.roles where id = old.role_id;
    if v_role_key = 'super_admin' then
      select count(*) into v_count from public.user_roles where role_id = old.role_id;
      if v_count <= 1 then
        raise exception 'Cannot remove the last Super Admin account.';
      end if;
    end if;
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_super_admin_ur on public.user_roles;
create trigger trg_protect_super_admin_ur
  before delete on public.user_roles
  for each row execute function public.protect_super_admin_role();

-- Prevent deleting or renaming the core super_admin system role
create or replace function public.protect_system_roles()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'DELETE' and old.is_system then
    raise exception 'System roles cannot be deleted.';
  end if;
  if tg_op = 'UPDATE' and old.key = 'super_admin' and new.key <> 'super_admin' then
    raise exception 'The super_admin role key cannot be changed.';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

drop trigger if exists trg_protect_system_roles on public.roles;
create trigger trg_protect_system_roles
  before update or delete on public.roles
  for each row execute function public.protect_system_roles();

-- Generic immutable audit log trigger
create or replace function public.audit_trigger_fn()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_record_id text;
begin
  v_record_id := case
    when tg_op = 'DELETE' then coalesce((to_jsonb(old)->>'id'), '')
    else coalesce((to_jsonb(new)->>'id'), '')
  end;

  insert into public.audit_logs (actor_id, action, table_name, record_id, old_data, new_data)
  values (
    auth.uid(),
    tg_op,
    tg_table_name,
    v_record_id,
    case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) else null end,
    case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) else null end
  );

  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

drop trigger if exists trg_audit_roles on public.roles;
create trigger trg_audit_roles after insert or update or delete on public.roles
  for each row execute function public.audit_trigger_fn();

drop trigger if exists trg_audit_user_roles on public.user_roles;
create trigger trg_audit_user_roles after insert or update or delete on public.user_roles
  for each row execute function public.audit_trigger_fn();

drop trigger if exists trg_audit_role_perms on public.role_permissions;
create trigger trg_audit_role_perms after insert or update or delete on public.role_permissions
  for each row execute function public.audit_trigger_fn();

drop trigger if exists trg_audit_profiles on public.profiles;
create trigger trg_audit_profiles after update or delete on public.profiles
  for each row execute function public.audit_trigger_fn();

-- ----------------------------------------------------------------------------
-- 6. ONE-TIME OWNER BOOTSTRAP (Callable ONLY from SQL Editor / service_role!)
-- Refuses to run if ANY super_admin already exists.
-- ----------------------------------------------------------------------------
create or replace function public.claim_initial_super_admin(p_email text)
returns text
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_existing_count int;
  v_user_id uuid;
  v_role_id uuid;
begin
  select id into v_role_id from public.roles where key = 'super_admin' limit 1;
  if v_role_id is null then
    raise exception 'super_admin role is missing. Run migrations first.';
  end if;

  select count(*) into v_existing_count from public.user_roles where role_id = v_role_id;
  if v_existing_count > 0 then
    raise exception 'A Super Admin already exists. Initial bootstrap is permanently locked.';
  end if;

  select id into v_user_id from auth.users where lower(email) = lower(trim(p_email)) limit 1;
  if v_user_id is null then
    raise exception 'No auth user found with email %. Sign up first, then rerun.', p_email;
  end if;

  insert into public.user_roles (user_id, role_id, assigned_by)
  values (v_user_id, v_role_id, v_user_id)
  on conflict do nothing;

  update public.profiles
  set account_type = 'staff', is_verified = true, is_active = true, is_banned = false
  where id = v_user_id;

  return 'Super Admin granted exclusively to ' || p_email;
end;
$$;

revoke execute on function public.claim_initial_super_admin(text) from public, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 7. SEED THE 9 CORE ROLES & GRANULAR PERMISSIONS MATRIX
-- ----------------------------------------------------------------------------
insert into public.roles (key, name_ar, description_ar, is_system, is_staff_role) values
  ('super_admin',      'مالك المنصة',        'تحكم كامل بجميع وظائف وصلاحيات وإعدادات المنصة', true,  true),
  ('general_manager',  'مدير عام',           'إدارة التشغيل اليومي حسب الصلاحيات الممنوحة',      true,  true),
  ('moderator',        'مشرف',               'مراجعة الإعلانات والمحتوى والتقييمات والبلاغات',    true,  true),
  ('product_manager',  'مسؤول منتجات',       'إدارة الموتوسيكلات والمخزون والصور والفئات',        true,  true),
  ('content_manager',  'مسؤول محتوى',        'إدارة الصفحات والنصوص والبنرات والـ SEO',          true,  true),
  ('customer_support', 'مسؤول خدمة عملاء',   'إدارة الاستفسارات والرسائل والتواصل مع العملاء',   true,  true),
  ('accountant',       'مسؤول حسابات',       'إدارة الباقات والاشتراكات والفواتير والتقارير المالية', true, true),
  ('dealer',           'تاجر / معرض',        'إدارة صفحته التجارية وإعلاناته الخاصة فقط',         true,  false),
  ('user',             'مستخدم عادي',        'تصفح المنصة وإدارة حسابه ومفضلته وإعلاناته',        true,  false)
on conflict (key) do nothing;

insert into public.permissions (key, module, action, name_ar) values
  ('dashboard.view',       'dashboard',     'view',    'عرض لوحة التحكم الرئيسية'),
  ('listings.view',        'listings',      'view',    'مشاهدة جميع الإعلانات (شامل المراجعة)'),
  ('listings.create',      'listings',      'create',  'إضافة إعلان جديد'),
  ('listings.update',      'listings',      'update',  'تعديل الإعلانات'),
  ('listings.delete',      'listings',      'delete',  'حذف الإعلانات'),
  ('listings.publish',     'listings',      'publish', 'نشر وإيقاف وتمييز الإعلانات'),
  ('listings.approve',     'listings',      'approve', 'الموافقة أو الرفض على الإعلانات'),
  ('cms.view',             'cms',           'view',    'مشاهدة محرر المحتوى والصفحات'),
  ('cms.update',           'cms',           'update',  'تعديل النصوص والصور والأقسام'),
  ('cms.publish',          'cms',           'publish', 'نشر وتراجع عن تعديلات المحتوى'),
  ('users.view',           'users',         'view',    'مشاهدة قاعدة المستخدمين'),
  ('users.manage',         'users',         'manage',  'تعديل وتوثيق وتعطيل وحظر المستخدمين'),
  ('dealers.view',         'dealers',       'view',    'مشاهدة المعارض والتجار'),
  ('dealers.manage',       'dealers',       'manage',  'إدارة وتوثيق المعارض'),
  ('roles.view',           'roles',         'view',    'مشاهدة الأدوار والصلاحيات'),
  ('roles.manage',         'roles',         'manage',  'إنشاء وتعديل الأدوار وتعيين الصلاحيات'),
  ('inquiries.view',       'inquiries',     'view',    'مشاهدة استفسارات العملاء'),
  ('inquiries.manage',     'inquiries',     'manage',  'الرد وإغلاق الاستفسارات'),
  ('reviews.approve',      'reviews',       'approve', 'مراجعة التقييمات والبلاغات'),
  ('plans.manage',         'plans',         'manage',  'إدارة الباقات والأسعار والخصومات'),
  ('subscriptions.manage', 'subscriptions', 'manage',  'إدارة الاشتراكات والفواتير'),
  ('analytics.view',       'analytics',     'view',    'عرض التقارير والتحليلات'),
  ('audit_logs.view',      'audit_logs',    'view',    'عرض سجل العمليات ومحاولات الدخول'),
  ('backups.manage',       'backups',       'manage',  'إنشاء واستعادة النسخ الاحتياطية'),
  ('settings.manage',      'settings',      'manage',  'تعديل الإعدادات العامة للمنصة')
on conflict (key) do nothing;

-- Assign default least-privilege matrix to staff roles (super_admin automatically has all via is_super_admin)
with mapping(role_key, perm_key) as (values
  ('general_manager','dashboard.view'), ('general_manager','listings.view'), ('general_manager','listings.update'),
  ('general_manager','listings.publish'), ('general_manager','listings.approve'), ('general_manager','cms.view'),
  ('general_manager','users.view'), ('general_manager','dealers.view'), ('general_manager','dealers.manage'),
  ('general_manager','inquiries.view'), ('general_manager','reviews.approve'), ('general_manager','analytics.view'),
  ('moderator','dashboard.view'), ('moderator','listings.view'), ('moderator','listings.approve'),
  ('moderator','reviews.approve'), ('moderator','users.view'),
  ('product_manager','dashboard.view'), ('product_manager','listings.view'), ('product_manager','listings.create'),
  ('product_manager','listings.update'), ('product_manager','listings.publish'),
  ('content_manager','dashboard.view'), ('content_manager','cms.view'), ('content_manager','cms.update'),
  ('content_manager','cms.publish'),
  ('customer_support','dashboard.view'), ('customer_support','inquiries.view'), ('customer_support','inquiries.manage'),
  ('customer_support','users.view'),
  ('accountant','dashboard.view'), ('accountant','plans.manage'), ('accountant','subscriptions.manage'),
  ('accountant','analytics.view')
)
insert into public.role_permissions (role_id, permission_id)
select r.id, p.id
from mapping m
join public.roles r on r.key = m.role_key
join public.permissions p on p.key = m.perm_key
on conflict do nothing;

-- ----------------------------------------------------------------------------
-- 8. ROW-LEVEL SECURITY (RLS) ON ALL TABLES IN MIGRATION 001
-- ----------------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.user_roles enable row level security;
alter table public.login_attempts enable row level security;
alter table public.audit_logs enable row level security;
alter table public.backups_log enable row level security;

-- profiles policies
drop policy if exists "profiles_select_own_or_admin" on public.profiles;
create policy "profiles_select_own_or_admin" on public.profiles
  for select using (id = auth.uid() or public.has_permission('users.view'));

drop policy if exists "profiles_update_own_or_admin" on public.profiles;
create policy "profiles_update_own_or_admin" on public.profiles
  for update using (id = auth.uid() or public.has_permission('users.manage'))
  with check (id = auth.uid() or public.has_permission('users.manage'));

drop policy if exists "profiles_delete_super_only" on public.profiles;
create policy "profiles_delete_super_only" on public.profiles
  for delete using (public.is_super_admin());

-- roles policies
drop policy if exists "roles_select_authenticated" on public.roles;
create policy "roles_select_authenticated" on public.roles
  for select using (auth.uid() is not null);

drop policy if exists "roles_manage_super_or_perm" on public.roles;
create policy "roles_manage_super_or_perm" on public.roles
  for all using (public.is_super_admin() or public.has_permission('roles.manage'))
  with check (public.is_super_admin() or public.has_permission('roles.manage'));

-- permissions policies
drop policy if exists "perms_select_staff_or_super" on public.permissions;
create policy "perms_select_staff_or_super" on public.permissions
  for select using (public.is_staff() or public.is_super_admin());

drop policy if exists "perms_manage_super_only" on public.permissions;
create policy "perms_manage_super_only" on public.permissions
  for all using (public.is_super_admin()) with check (public.is_super_admin());

-- role_permissions policies
drop policy if exists "rp_select_staff_or_super" on public.role_permissions;
create policy "rp_select_staff_or_super" on public.role_permissions
  for select using (public.is_staff() or public.is_super_admin());

drop policy if exists "rp_manage_super_or_perm" on public.role_permissions;
create policy "rp_manage_super_or_perm" on public.role_permissions
  for all using (public.is_super_admin() or public.has_permission('roles.manage'))
  with check (public.is_super_admin() or public.has_permission('roles.manage'));

-- user_roles policies (only super_admin can assign super_admin role!)
drop policy if exists "ur_select_own_or_admin" on public.user_roles;
create policy "ur_select_own_or_admin" on public.user_roles
  for select using (user_id = auth.uid() or public.has_permission('roles.view') or public.has_permission('users.view'));

drop policy if exists "ur_insert_authorized" on public.user_roles;
create policy "ur_insert_authorized" on public.user_roles
  for insert with check (
    public.is_super_admin()
    or (
      public.has_permission('roles.manage')
      and not exists (select 1 from public.roles r where r.id = role_id and r.key = 'super_admin')
    )
  );

drop policy if exists "ur_delete_authorized" on public.user_roles;
create policy "ur_delete_authorized" on public.user_roles
  for delete using (
    public.is_super_admin()
    or (
      public.has_permission('roles.manage')
      and not exists (select 1 from public.roles r where r.id = role_id and r.key = 'super_admin')
    )
  );

-- login_attempts policies (read-only for authorized staff; inserts go through RPC)
drop policy if exists "login_attempts_select_admin" on public.login_attempts;
create policy "login_attempts_select_admin" on public.login_attempts
  for select using (public.is_super_admin() or public.has_permission('audit_logs.view'));

-- audit_logs policies (immutable append-only)
drop policy if exists "audit_logs_select_admin" on public.audit_logs;
create policy "audit_logs_select_admin" on public.audit_logs
  for select using (public.is_super_admin() or public.has_permission('audit_logs.view'));

-- backups_log policies
drop policy if exists "backups_log_manage" on public.backups_log;
create policy "backups_log_manage" on public.backups_log
  for all using (public.is_super_admin() or public.has_permission('backups.manage'))
  with check (public.is_super_admin() or public.has_permission('backups.manage'));
