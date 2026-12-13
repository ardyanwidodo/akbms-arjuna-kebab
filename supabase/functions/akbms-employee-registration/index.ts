import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store, max-age=0" } });

function randomToken() {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
}
async function sha256(value: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value.toLowerCase()));
  return Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, "0")).join("");
}
function validEmail(value: string) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value) && value.length <= 254;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return json({ error: "Konfigurasi server belum lengkap." }, 500);

  const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Permintaan tidak valid." }, 400); }
  const action = String(body.action || "");

  if (action === "create_invite") {
    const bearer = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    if (!bearer) return json({ error: "Login diperlukan." }, 401);
    const caller = createClient(url, anon, {
      global: { headers: { Authorization: "Bearer " + bearer } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authData, error: authError } = await caller.auth.getUser();
    if (authError || !authData.user) return json({ error: "Sesi login tidak valid." }, 401);

    // The legacy global-role helper checks membership only. Also require an
    // active profile here so a disabled Owner/Admin Pusat cannot issue invites.
    const { data: profile, error: profileError } = await admin
      .from("profiles")
      .select("is_active")
      .eq("id", authData.user.id)
      .maybeSingle();
    if (profileError) return json({ error: "Status akun gagal diperiksa." }, 500);
    if (!profile?.is_active) return json({ error: "Akun tidak aktif dan tidak dapat membuat undangan." }, 403);

    const { data: allowed, error: roleError } = await admin.rpc("akbms_is_global_admin", {
      check_user_id: authData.user.id,
    });
    if (roleError) return json({ error: "Pemeriksaan hak akses gagal." }, 500);
    if (!allowed) return json({ error: "Hanya Owner atau Admin Pusat yang dapat membuat tautan undangan." }, 403);

    const token = randomToken();
    const tokenHash = await sha256(token);
    const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString();
    const { data: invite, error: insertError } = await admin
      .from("employee_registration_invites")
      .insert({ token_hash: tokenHash, created_by: authData.user.id, expires_at: expiresAt })
      .select("id,expires_at")
      .single();
    if (insertError || !invite) return json({ error: "Tautan undangan gagal dibuat." }, 500);

    const registrationUrl = "https://ardyanwidodo.github.io/akbms-arjuna-kebab/AKBMS_Daftar_Karyawan_Invite.html?token=" + token;
    return json({
      success: true,
      registration_url: registrationUrl,
      expires_at: invite.expires_at,
      message: "Tautan undangan berhasil dibuat. Bagikan secara pribadi melalui WhatsApp atau SMS.",
    });
  }

  if (action === "register") {
    const token = String(body.token || "").trim().toLowerCase();
    const email = String(body.email || "").trim().toLowerCase();
    const password = String(body.password || "");
    const fullName = String(body.full_name || "").trim();
    const phone = String(body.phone || "").trim();
    if (!/^[0-9a-f]{64}$/.test(token)) return json({ error: "Tautan undangan tidak valid." }, 400);
    if (!validEmail(email)) return json({ error: "Alamat email tidak valid." }, 400);
    if (password.length < 8 || password.length > 128) return json({ error: "Password harus 8–128 karakter." }, 400);
    if (fullName.length < 2 || fullName.length > 120) return json({ error: "Nama lengkap wajib diisi (2–120 karakter)." }, 400);
    if (phone.length < 8 || phone.length > 30) return json({ error: "Nomor WhatsApp/telepon tidak valid." }, 400);

    const tokenHash = await sha256(token);
    const { data: invite, error: inviteError } = await admin
      .from("employee_registration_invites")
      .select("id,expires_at,status,registered_user_id")
      .eq("token_hash", tokenHash)
      .eq("status", "pending")
      .gt("expires_at", new Date().toISOString())
      .maybeSingle();
    if (inviteError) return json({ error: "Undangan gagal diperiksa." }, 500);
    if (!invite) return json({ error: "Tautan undangan tidak valid atau sudah kedaluwarsa." }, 400);

    const verifier = createClient(url, anon, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const verifyCandidatePassword = async () => {
      const { error } = await verifier.auth.signInWithPassword({ email, password });
      return !error;
    };
    const linkUserToInvite = async (candidateUserId: string) => {
      const { data, error } = await admin
        .from("employee_registration_invites")
        .update({ registered_user_id: candidateUserId })
        .eq("id", invite.id)
        .eq("status", "pending")
        .is("registered_user_id", null)
        .select("id")
        .maybeSingle();
      return !error && !!data;
    };

    let userId: string | null = invite.registered_user_id || null;
    if (userId) {
      const { data: existing, error: getError } = await admin.auth.admin.getUserById(userId);
      if (
        getError || !existing.user ||
        (existing.user.email || "").toLowerCase() !== email ||
        existing.user.user_metadata?.akbms_registration_invite_id !== invite.id
      ) {
        return json({ error: "Undangan sudah terhubung ke akun yang tidak cocok. Hubungi Owner." }, 409);
      }

      // The invite token must never become a password-reset credential.
      // A retry is allowed only when the candidate proves the original password.
      if (!(await verifyCandidatePassword())) {
        return json({ error: "Pendaftaran sudah dimulai untuk email ini. Gunakan password awal yang sama atau hubungi Owner." }, 401);
      }
    } else {
      const { data: created, error: createError } = await admin.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
        user_metadata: { full_name: fullName, phone, akbms_registration_invite_id: invite.id },
      });

      if (created.user) {
        userId = created.user.id;
      } else if (createError) {
        // Recover only an Auth account carrying this exact invite ID. This
        // closes the crash window after createUser succeeds but before the
        // invite row is linked; an unrelated pre-existing account is rejected.
        let recoveredUser: { id: string; email?: string; user_metadata?: Record<string, unknown> } | null = null;
        for (let page = 1; page <= 10; page++) {
          const { data: usersPage, error: listError } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
          if (listError) return json({ error: "Akun pendaftaran belum dapat dipulihkan. Hubungi Owner." }, 503);
          recoveredUser = usersPage.users.find(user =>
            (user.email || "").toLowerCase() === email &&
            user.user_metadata?.akbms_registration_invite_id === invite.id
          ) || null;
          if (recoveredUser || usersPage.users.length < 1000) break;
        }
        if (!recoveredUser) {
          // Do not disclose whether an unrelated email exists in Auth.
          return json({ error: "Akun gagal dibuat. Periksa data pendaftaran atau hubungi Owner." }, 400);
        }
        userId = recoveredUser.id;
        if (!(await verifyCandidatePassword())) {
          return json({ error: "Akun pendaftaran ditemukan, tetapi password awal tidak cocok. Hubungi Owner." }, 401);
        }
      } else {
        return json({ error: "Akun gagal dibuat. Silakan ulangi atau hubungi Owner." }, 500);
      }

      if (!userId) return json({ error: "Akun pendaftaran tidak dapat dipastikan." }, 500);
      const linked = await linkUserToInvite(userId);
      if (!linked) {
        // Never delete an Auth user here: the invite may already have been
        // linked by a concurrent request, and deletion could destroy that account.
        const { data: latestInvite, error: latestError } = await admin
          .from("employee_registration_invites")
          .select("registered_user_id,status")
          .eq("id", invite.id)
          .maybeSingle();
        if (latestError || latestInvite?.status !== "pending" || latestInvite.registered_user_id !== userId) {
          return json({ error: "Undangan sedang diproses. Muat ulang tautan atau hubungi Owner." }, 409);
        }
      }
    }

    return json({ success: true, email, message: "Akun berhasil dibuat tanpa verifikasi email. Lanjutkan unggah KTP." });
  }

  return json({ error: "Aksi tidak dikenal." }, 400);
});
