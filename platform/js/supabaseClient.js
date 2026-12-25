// Safe Supabase client bootstrapper for Al-Refaey Motorcycles Platform (Phase 2)
// Explicitly blocks accidental usage of service_role or secret keys in the browser.

(function () {
  const CFG_KEY = "elrefaey_supabase_public_cfg_v1";

  function decodeJwtPayload(token) {
    try {
      const parts = String(token).split(".");
      if (parts.length !== 3) return null;
      const b64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
      return JSON.parse(atob(b64));
    } catch {
      return null;
    }
  }

  function validatePublicKey(url, key) {
    const cleanUrl = String(url || "").trim().replace(/\/+$/, "");
    const cleanKey = String(key || "").trim();
    if (!cleanUrl || !cleanKey) {
      return { ok: false, error: "يرجى إدخال Project URL والمفتاح العام Publishable / Anon Key." };
    }
    if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(cleanUrl)) {
      return { ok: false, error: "صيغة Project URL غير صحيحة (يجب أن تنتهي بـ .supabase.co عبر HTTPS)." };
    }
    if (/^sb_secret_/i.test(cleanKey)) {
      return { ok: false, error: "تحذير أمني: هذا مفتاح سري (sb_secret_)! ممنوع استخدامه في المتصفح." };
    }
    const payload = decodeJwtPayload(cleanKey);
    if (payload && payload.role && payload.role !== "anon") {
      return { ok: false, error: `تحذير أمني: دور المفتاح هو "${payload.role}" وليس "anon". ممنوع إدخال service_role هنا.` };
    }
    return { ok: true, url: cleanUrl, key: cleanKey };
  }

  function readSavedConfig() {
    if (window.ELREFAEY_CONFIG && window.ELREFAEY_CONFIG.SUPABASE_URL && window.ELREFAEY_CONFIG.SUPABASE_ANON_KEY) {
      return { url: window.ELREFAEY_CONFIG.SUPABASE_URL, key: window.ELREFAEY_CONFIG.SUPABASE_ANON_KEY, source: "config.local.js" };
    }
    try {
      const raw = localStorage.getItem(CFG_KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        if (parsed.url && parsed.key) return { url: parsed.url, key: parsed.key, source: "browser" };
      }
    } catch {}
    return null;
  }

  function saveConfig(url, key) {
    const v = validatePublicKey(url, key);
    if (!v.ok) return v;
    localStorage.setItem(CFG_KEY, JSON.stringify({ url: v.url, key: v.key }));
    return v;
  }

  function clearConfig() {
    localStorage.removeItem(CFG_KEY);
  }

  function createClient() {
    const cfg = readSavedConfig();
    if (!cfg) return { client: null, error: null, config: null };
    const v = validatePublicKey(cfg.url, cfg.key);
    if (!v.ok) return { client: null, error: v.error, config: null };
    if (!window.supabase || typeof window.supabase.createClient !== "function") {
      return { client: null, error: "تعذر تحميل مكتبة Supabase SDK.", config: null };
    }
    const client = window.supabase.createClient(v.url, v.key, {
      auth: {
        autoRefreshToken: true,
        persistSession: true,
        detectSessionInUrl: true,
        storageKey: "elrefaey_platform_auth"
      }
    });
    return { client, error: null, config: { url: v.url, source: cfg.source } };
  }

  window.ElrefaeySupabase = {
    validatePublicKey,
    readSavedConfig,
    saveConfig,
    clearConfig,
    createClient
  };
})();
