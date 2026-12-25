// Dynamic RBAC, User Management & Audit Log module (DB-enforced via Supabase RLS)

window.ElrefaeyRBAC = (function () {
  async function getMyAccess(client) {
    const { data, error } = await client.rpc("get_my_access");
    if (error) return { data: null, error };
    return { data, error: null };
  }

  function hasPerm(access, permKey) {
    if (!access) return false;
    if (access.is_super_admin) return true;
    return Array.isArray(access.permissions) && access.permissions.includes(permKey);
  }

  async function listRolesWithPerms(client) {
    const [rRes, pRes, rpRes] = await Promise.all([
      client.from("roles").select("*").order("is_system", { ascending: false }).order("created_at"),
      client.from("permissions").select("*").order("module").order("action"),
      client.from("role_permissions").select("*")
    ]);
    return {
      roles: rRes.data || [],
      permissions: pRes.data || [],
      rolePermissions: rpRes.data || [],
      error: rRes.error || pRes.error || rpRes.error
    };
  }

  async function createCustomRole(client, key, nameAr, descriptionAr, isStaffRole) {
    return client.from("roles").insert({
      key: key.trim().toLowerCase().replace(/[^a-z0-9_]/g, "_"),
      name_ar: nameAr.trim(),
      description_ar: (descriptionAr || "").trim(),
      is_system: false,
      is_staff_role: !!isStaffRole
    }).select().single();
  }

  async function toggleRolePermission(client, roleId, permId, grant) {
    if (grant) {
      return client.from("role_permissions").insert({ role_id: roleId, permission_id: permId });
    }
    return client.from("role_permissions").delete().match({ role_id: roleId, permission_id: permId });
  }

  async function listUsers(client) {
    const [uRes, urRes, rRes] = await Promise.all([
      client.from("profiles").select("*").order("created_at", { ascending: false }).limit(200),
      client.from("user_roles").select("user_id, role_id"),
      client.from("roles").select("id, key, name_ar")
    ]);
    const roleMap = Object.fromEntries((rRes.data || []).map(r => [r.id, r]));
    const users = (uRes.data || []).map(u => ({
      ...u,
      roles: (urRes.data || []).filter(ur => ur.user_id === u.id).map(ur => roleMap[ur.role_id]).filter(Boolean)
    }));
    return { users, allRoles: rRes.data || [], error: uRes.error || urRes.error || rRes.error };
  }

  async function assignRole(client, userId, roleId, assignedBy) {
    return client.from("user_roles").insert({ user_id: userId, role_id: roleId, assigned_by: assignedBy });
  }

  async function revokeRole(client, userId, roleId) {
    return client.from("user_roles").delete().match({ user_id: userId, role_id: roleId });
  }

  async function updateUserFlags(client, userId, patch) {
    return client.from("profiles").update(patch).eq("id", userId);
  }

  async function listAuditLogs(client, limit = 50) {
    return client.from("audit_logs").select("*").order("created_at", { ascending: false }).limit(limit);
  }

  async function listLoginAttempts(client, limit = 50) {
    return client.from("login_attempts").select("*").order("created_at", { ascending: false }).limit(limit);
  }

  return {
    getMyAccess, hasPerm, listRolesWithPerms, createCustomRole,
    toggleRolePermission, listUsers, assignRole, revokeRole,
    updateUserFlags, listAuditLogs, listLoginAttempts
  };
})();
