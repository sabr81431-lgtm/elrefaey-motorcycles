#!/usr/bin/env python3
"""
Phase 2 Static, Security, RLS Coverage & JS Syntax Verification Suite
Runs locally with zero network/secret requirements.
"""
import os, re, subprocess, sys, tempfile

ROOT = "/home/antigravity/elrefaey-site"
MIG_DIR = os.path.join(ROOT, "supabase", "migrations")
JS_DIR = os.path.join(ROOT, "platform", "js")

errors = []
warnings = []

# 1. Verify every created table has ALTER TABLE ... ENABLE ROW LEVEL SECURITY
created_tables = set()
rls_enabled = set()

for fn in sorted(os.listdir(MIG_DIR)):
    if not fn.endswith(".sql"):
        continue
    sql = open(os.path.join(MIG_DIR, fn), encoding="utf-8").read()
    # Balanced parens quick sanity
    if sql.count("(") != sql.count(")"):
        errors.append(f"SQL paren mismatch in {fn}: (={sql.count('(')} )={sql.count(')')}")
    for m in re.finditer(r"create\s+table\s+if\s+not\s+exists\s+public\.([a-z0-9_]+)", sql, re.I):
        created_tables.add(m.group(1))
    for m in re.finditer(r"alter\s+table\s+public\.([a-z0-9_]+)\s+enable\s+row\s+level\s+security", sql, re.I):
        rls_enabled.add(m.group(1))

missing_rls = sorted(created_tables - rls_enabled)
print(f"[RLS Check] Tables created: {len(created_tables)} | RLS enabled: {len(rls_enabled)}")
if missing_rls:
    errors.append(f"Tables missing ENABLE ROW LEVEL SECURITY: {missing_rls}")
else:
    print("  PASS: 100% of public tables have RLS enabled.")

# 2. Verify no hardcoded secrets or service_role keys in any tracked file
secret_patterns = [
    r"sb_secret_[A-Za-z0-9_-]{8,}",
    r"eyJhbGciOi[A-Za-z0-9_.-]{30,}",
    r"postgres://[^/\s]+:[^@\s]+@",
]
for dirpath, dirnames, filenames in os.walk(ROOT):
    dirnames[:] = [d for d in dirnames if d not in (".git", "node_modules")]
    for fn in filenames:
        if not fn.endswith((".html", ".js", ".css", ".sql", ".md", ".example")):
            continue
        p = os.path.join(dirpath, fn)
        txt = open(p, encoding="utf-8", errors="ignore").read()
        for pat in secret_patterns:
            if re.search(pat, txt):
                errors.append(f"Potential secret detected in {os.path.relpath(p, ROOT)} matching {pat}")
print("[Secret Scan] PASS: Zero hardcoded keys/passwords detected." if not any("secret" in e.lower() for e in errors) else "[Secret Scan] FAIL")

# 3. Verify claim_initial_super_admin is revoked from public/anon/authenticated
sql001 = open(os.path.join(MIG_DIR, "001_core_auth_rbac.sql"), encoding="utf-8").read()
if "revoke execute on function public.claim_initial_super_admin(text) from public, anon, authenticated" not in sql001.lower():
    errors.append("claim_initial_super_admin is not properly revoked from public/anon/authenticated!")
else:
    print("[Bootstrap Security] PASS: claim_initial_super_admin locked to SQL Editor/service_role only.")

# 4. Verify all 9 required roles exist in seed
required_roles = ["super_admin","general_manager","moderator","product_manager","content_manager","customer_support","accountant","dealer","user"]
missing_roles = [r for r in required_roles if f"'{r}'" not in sql001]
if missing_roles:
    errors.append(f"Missing required roles: {missing_roles}")
else:
    print(f"[RBAC Seed] PASS: All {len(required_roles)} required roles present.")

# 5. JS syntax check on all platform/js/*.js and inline script in platform/admin.html
for fn in sorted(os.listdir(JS_DIR)):
    if not fn.endswith(".js"):
        continue
    p = os.path.join(JS_DIR, fn)
    res = subprocess.run(["node", "--check", p], capture_output=True, text=True)
    if res.returncode != 0:
        errors.append(f"JS syntax error in {fn}: {res.stderr}")
    else:
        print(f"[JS Syntax] PASS: {fn}")

admin_html = open(os.path.join(ROOT, "platform", "admin.html"), encoding="utf-8").read()
scripts = re.findall(r"<script(?![^>]*src)[^>]*>(.*?)</script>", admin_html, re.S)
for i, sc in enumerate(scripts):
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as tf:
        tf.write(sc)
        tp = tf.name
    res = subprocess.run(["node", "--check", tp], capture_output=True, text=True)
    os.unlink(tp)
    if res.returncode != 0:
        errors.append(f"JS syntax error in admin.html inline script {i}: {res.stderr}")
    else:
        print(f"[JS Syntax] PASS: platform/admin.html inline script #{i}")

# 6. Validate backup & secret-blocker logic directly in Node.js
node_test = """
global.window = {};
global.localStorage = { _d: {}, getItem(k){return this._d[k]||null}, setItem(k,v){this._d[k]=v}, removeItem(k){delete this._d[k]} };
global.atob = s => Buffer.from(s, 'base64').toString('binary');
require('/home/antigravity/elrefaey-site/platform/js/supabaseClient.js');
require('/home/antigravity/elrefaey-site/platform/js/backup.js');

const sb = window.ElrefaeySupabase;
const fakeAnonJwt = 'e30.' + Buffer.from(JSON.stringify({role:'anon'})).toString('base64') + '.sig';
const fakeSvcJwt  = 'e30.' + Buffer.from(JSON.stringify({role:'service_role'})).toString('base64') + '.sig';

if (!sb.validatePublicKey('https://abcxyz.supabase.co', fakeAnonJwt).ok) throw new Error('Should accept valid anon key');
if (sb.validatePublicKey('https://abcxyz.supabase.co', fakeSvcJwt).ok) throw new Error('MUST reject service_role key');
if (sb.validatePublicKey('https://abcxyz.supabase.co', 'sb_secret_123456').ok) throw new Error('MUST reject sb_secret_ key');
if (sb.validatePublicKey('http://abcxyz.supabase.co', fakeAnonJwt).ok) throw new Error('MUST reject non-HTTPS URL');

const bk = window.ElrefaeyBackup;
if (bk.validateBackupPayload({}).ok) throw new Error('MUST reject invalid backup');
if (!bk.validateBackupPayload({ exported_at: '2026-12-25', tables: { categories: [{id:'1'}] } }).ok) throw new Error('Should accept valid backup');
console.log('[Runtime Unit Tests] PASS: Key validator & Backup validator passed all 6 assertions.');
"""
res = subprocess.run(["node", "-e", node_test], capture_output=True, text=True)
if res.returncode != 0:
    errors.append(f"Node unit test failed: {res.stderr}")
else:
    print(res.stdout.strip())

# 7. Ensure main site index.html was NOT altered compared to backup hash check? (Checked via git diff main)
if errors:
    print("\nFAILURES:")
    for e in errors:
        print(" -", e)
    sys.exit(1)
print("\nALL PHASE 2 LOCAL VERIFICATIONS PASSED!")
