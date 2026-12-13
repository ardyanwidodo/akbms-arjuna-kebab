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

    let userId: string | null = invite.registered_user_id || null;
    if (userId) {
      const { data: existing, error: getError } = await admin.auth.admin.getUserById(userId);
      if (getError || !existing.user || (existing.user.email || "").toLowerCase() !== email) {
        return json({ error: "Undangan sudah terhubung ke email lain. Hubungi Owner." }, 409);
      }

      // The invite token must never become a password-reset credential.
      // A retry is allowed only when the candidate proves possession of the
      // password created during the first registration attempt.
      const verifier = createClient(url, anon, {
        auth: { persistSession: false, autoRefreshToken: false },
      });
      const { error: passwordError } = await verifier.auth.signInWithPassword({ email, password });
      if (passwordError) {
        return json({ error: "Pendaftaran sudah dimulai untuk email ini. Gunakan password awal yang sama atau hubungi Owner." }, 401);
      }
    } else {
      const { data: created, error: createError } = await admin.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
        user_metadata: { full_name: fullName, phone, akbms_registration_invite_id: invite.id },
      });
      if (createError || !created.user) {
        // Do not disclose whether an email already exists in the authentication system.
        return json({ error: "Akun gagal dibuat. Periksa data pendaftaran atau hubungi Owner." }, 400);
      }
      userId = created.user.id;
      const { data: linked, error: linkError } = await admin
        .from("employee_registration_invites")
        .update({ registered_user_id: userId })
        .eq("id", invite.id)
        .eq("status", "pending")
        .is("registered_user_id", null)
        .select("id")
        .maybeSingle();
      if (linkError || !linked) {
        await admin.auth.admin.deleteUser(userId);
        return json({ error: "Undangan sedang diproses atau sudah digunakan. Silakan muat ulang tautan." }, 409);
      }
    }

    return json({ success: true, email, message: "Akun berhasil dibuat tanpa verifikasi email. Lanjutkan unggah KTP." });
  }

  return json({ error: "Aksi tidak dikenal." }, 400);
});
