// Backup & Restore Manager (essential for Supabase Free Tier which has no auto-backups)

window.ElrefaeyBackup = (function () {
  const BACKUP_TABLES = [
    "site_settings",
    "governorates",
    "categories",
    "roles",
    "permissions",
    "role_permissions",
    "cms_pages",
    "cms_sections",
    "dealers",
    "listings",
    "listing_media",
    "inquiries",
    "reviews",
    "reports"
  ];

  async function exportBackup(client, actorId) {
    const payload = {
      schema_version: "2.0",
      exported_at: new Date().toISOString(),
      tables: {}
    };
    let totalRows = 0;
    const errors = [];

    for (const table of BACKUP_TABLES) {
      const { data, error } = await client.from(table).select("*").limit(5000);
      if (error) {
        errors.push(`${table}: ${error.message}`);
        payload.tables[table] = [];
      } else {
        payload.tables[table] = data || [];
        totalRows += (data || []).length;
      }
    }

    // Log backup event
    try {
      await client.from("backups_log").insert({
        created_by: actorId || null,
        backup_type: "json_export",
        tables_included: BACKUP_TABLES,
        row_count: totalRows,
        notes: errors.length ? `Warnings: ${errors.join("; ")}` : "Clean full export"
      });
    } catch {}

    const blob = new Blob([JSON.stringify(payload, null, 2)], { type: "application/json" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `elrefaey-platform-backup-${new Date().toISOString().slice(0, 10)}.json`;
    a.click();

    return { ok: true, totalRows, errors, tablesCount: BACKUP_TABLES.length };
  }

  function validateBackupPayload(obj) {
    if (!obj || typeof obj !== "object" || !obj.tables || typeof obj.tables !== "object") {
      return { ok: false, error: "ملف النسخة الاحتياطية غير صالح (ينقصه حقل tables)." };
    }
    const keys = Object.keys(obj.tables);
    if (!keys.length) return { ok: false, error: "ملف النسخة الاحتياطية فارغ." };
    return { ok: true, tables: keys, exportedAt: obj.exported_at || "غير معروف" };
  }

  async function restoreBackup(client, obj, actorId) {
    const check = validateBackupPayload(obj);
    if (!check.ok) return check;

    const results = [];
    for (const table of BACKUP_TABLES) {
      const rows = obj.tables[table];
      if (!Array.isArray(rows) || !rows.length) continue;
      // Restore safely via upsert (never wipes existing records blindly)
      const { error } = await client.from(table).upsert(rows);
      if (error) results.push({ table, ok: false, error: error.message, count: rows.length });
      else results.push({ table, ok: true, count: rows.length });
    }

    try {
      await client.from("backups_log").insert({
        created_by: actorId || null,
        backup_type: "restore",
        tables_included: results.map(r => r.table),
        row_count: results.filter(r => r.ok).reduce((s, r) => s + r.count, 0),
        notes: "JSON upsert restore"
      });
    } catch {}

    return { ok: results.every(r => r.ok), results };
  }

  async function listBackupLogs(client) {
    return client.from("backups_log").select("*").order("created_at", { ascending: false }).limit(20);
  }

  return { BACKUP_TABLES, exportBackup, validateBackupPayload, restoreBackup, listBackupLogs };
})();
