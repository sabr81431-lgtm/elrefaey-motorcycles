// Auth, Sessions, Password Management & 2FA (TOTP) module for Al-Refaey Platform

window.ElrefaeyAuth = (function () {
  async function logAttempt(client, email, succeeded, reason) {
    try {
      await client.rpc("log_login_attempt", {
        p_email: email || "",
        p_succeeded: !!succeeded,
        p_reason: reason || null,
        p_user_agent: (navigator.userAgent || "").slice(0, 250)
      });
    } catch {}
  }

  async function signIn(client, email, password) {
    const res = await client.auth.signInWithPassword({ email: email.trim(), password });
    await logAttempt(client, email, !res.error, res.error ? res.error.message : "login_success");
    return res;
  }

  async function signUp(client, email, password, fullName, phone) {
    const res = await client.auth.signUp({
      email: email.trim(),
      password,
      options: {
        data: { full_name: (fullName || "").trim(), phone: (phone || "").trim() }
      }
    });
    await logAttempt(client, email, !res.error, res.error ? res.error.message : "signup_success");
    return res;
  }

  async function signOutLocal(client) {
    return client.auth.signOut({ scope: "local" });
  }

  async function signOutAllDevices(client) {
    return client.auth.signOut({ scope: "global" });
  }

  async function sendPasswordReset(client, email) {
    return client.auth.resetPasswordForEmail(email.trim(), {
      redirectTo: window.location.href.split("#")[0].split("?")[0]
    });
  }

  async function changePassword(client, newPassword) {
    if (!newPassword || newPassword.length < 8) {
      return { error: { message: "كلمة المرور يجب أن تكون 8 أحرف على الأقل." } };
    }
    return client.auth.updateUser({ password: newPassword });
  }

  async function getSessionInfo(client) {
    const { data, error } = await client.auth.getSession();
    if (error || !data.session) return null;
    const s = data.session;
    return {
      user: s.user,
      expiresAt: s.expires_at ? new Date(s.expires_at * 1000) : null,
      amr: s.user?.app_metadata?.provider || "email",
      createdAt: s.user?.created_at ? new Date(s.user.created_at) : null,
      lastSignIn: s.user?.last_sign_in_at ? new Date(s.user.last_sign_in_at) : null
    };
  }

  async function listMfaFactors(client) {
    return client.auth.mfa.listFactors();
  }

  async function enrollTotp(client, friendlyName) {
    return client.auth.mfa.enroll({
      factorType: "totp",
      friendlyName: friendlyName || "Al-Refaey Owner Authenticator"
    });
  }

  async function verifyTotp(client, factorId, code) {
    const challenge = await client.auth.mfa.challenge({ factorId });
    if (challenge.error) return challenge;
    return client.auth.mfa.verify({
      factorId,
      challengeId: challenge.data.id,
      code: String(code || "").trim()
    });
  }

  async function unenrollTotp(client, factorId) {
    return client.auth.mfa.unenroll({ factorId });
  }

  return {
    signIn, signUp, signOutLocal, signOutAllDevices,
    sendPasswordReset, changePassword, getSessionInfo,
    listMfaFactors, enrollTotp, verifyTotp, unenrollTotp
  };
})();
