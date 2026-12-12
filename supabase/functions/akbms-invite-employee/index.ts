import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store, private" } });

function normalizePhone(value: unknown): string {
  let digits = String(value ?? "").replace(/[^0-9]/g, "");
  if (digits.startsWith("0")) digits = "62" + digits.slice(1);
  if (digits.startsWith("8")) digits = "62" + digits;
  if (digits.length < 9 || digits.length > 15 || !digits.startsWith("62")) {
    throw new Error("Gunakan nomor WhatsApp Indonesia yang aktif, contoh 081234567890.");
  }
  return digits;
}
function randomToken(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}
async function sha256(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const hash = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(hash)].map(x => x.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return json({ error: "Konfigurasi server belum lengkap." }, 500);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Permintaan tidak valid." }, 400); }
  const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });

  if (body?.action === "validate") {
    const token = String(body?.token || "");
    if (token.length < 40 || token.length > 128) return json({ valid: false, error: "Tautan undangan tidak valid." }, 400);
    const hash = await sha256(token);
    const { data, error } = await admin.from("employee_invitations")
      .select("phone,status,expires_at").eq("token_hash", hash).maybeSingle();
    if (error) return json({ valid: false, error: "Tidak dapat memeriksa undangan. Coba lagi." }, 500);
    if (!data || data.status !== "pending" || new Date(data.expires_at).getTime() <= Date.now()) {
      return json({ valid: false, error: "Undangan tidak berlaku, sudah digunakan, dicabut, atau kedaluwarsa." }, 404);
    }
    return json({ valid: true, phone: data.phone });
  }

  if (body?.action === "resume") {
    const token = String(body?.token || "");
    if (token.length < 40 || token.length > 128) return json({ valid: false, error: "Tautan undangan tidak valid." }, 400);
    const bearer = (req.headers.get("Authorization") || "").match(/^Bearer\\s+(.+)$/i)?.[1];
    if (!bearer) return json({ valid: false, error: "Sesi akun diperlukan untuk melanjutkan pendaftaran." }, 401);
    const caller = createClient(url, anon, { global: { headers: { Authorization: "Bearer " + bearer } } });
    const { data: userData, error: userError } = await caller.auth.getUser();
    if (userError || !userData.user) return json({ valid: false, error: "Sesi login tidak valid." }, 401);
    const hash = await sha256(token);
    const { data: invitation, error } = await admin.from("employee_invitations")
      .select("phone,status,expires_at,invited_auth_user_id").eq("token_hash", hash).maybeSingle();
    if (error) return json({ valid: false, error: "Tidak dapat memeriksa undangan." }, 500);
    if (!invitation || invitation.status !== "pending" || new Date(invitation.expires_at).getTime() <= Date.now()) {
      return json({ valid: false, error: "Undangan tidak berlaku, sudah digunakan, dicabut, atau kedaluwarsa." }, 404);
    }
    if (invitation.invited_auth_user_id !== userData.user.id) {
      return json({ valid: false, error: "Undangan ini tidak terikat ke akun yang sedang login." }, 403);
    }
    return json({ valid: true, phone: invitation.phone });
  }

  if (body?.action === "register") {
    const token = String(body?.token || "");
    const fullName = String(body?.full_name || "").trim();
    const email = String(body?.email || "").trim().toLowerCase();
    const password = String(body?.password || "");
    let phone: string;
    try { phone = normalizePhone(body?.phone); }
    catch (e) { return json({ error: (e as Error).message }, 400); }
    if (token.length < 40 || token.length > 128) return json({ error: "Tautan undangan tidak valid." }, 400);
    if (fullName.length < 2 || fullName.length > 120) return json({ error: "Nama lengkap harus 2–120 karakter." }, 400);
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) return json({ error: "Alamat email tidak valid." }, 400);
    if (password.length < 8 || password.length > 72) return json({ error: "Password harus 8–72 karakter." }, 400);

    const hash = await sha256(token);
    const { data: invitation, error: inviteError } = await admin.from("employee_invitations")
      .select("id,phone,status,expires_at,invited_auth_user_id").eq("token_hash", hash).maybeSingle();
    if (inviteError) return json({ error: "Tidak dapat memeriksa undangan. Coba lagi." }, 500);
    if (!invitation || invitation.status !== "pending" || new Date(invitation.expires_at).getTime() <= Date.now()) {
      return json({ error: "Undangan tidak berlaku, sudah digunakan, dicabut, atau kedaluwarsa." }, 404);
    }
    if (normalizePhone(invitation.phone) !== phone) return json({ error: "Nomor telepon tidak sesuai dengan undangan." }, 403);

    const publicClient = createClient(url, anon, { auth: { persistSession: false, autoRefreshToken: false } });

    if (invitation.invited_auth_user_id) {
      const { data: reservedUser, error: reservedUserError } =
        await admin.auth.admin.getUserById(invitation.invited_auth_user_id);
      if (reservedUserError || !reservedUser.user) {
        return json({ error: "Akun yang sebelumnya terikat ke undangan tidak ditemukan. Hubungi Owner." }, 409);
      }
      if (String(reservedUser.user.email || "").toLowerCase() !== email) {
        return json({ error: "Undangan ini sudah terikat ke akun yang dibuat sebelumnya. Gunakan email akun dan password yang sama." }, 409);
      }
      const { data: signedIn, error: signInError } =
        await publicClient.auth.signInWithPassword({ email, password });
      if (signInError || !signedIn.session) {
        return json({ error: "Akun undangan sudah dibuat. Masukkan password yang sama dengan pendaftaran sebelumnya." }, 401);
      }
      return json({
        success: true,
        session: {
          access_token: signedIn.session.access_token,
          refresh_token: signedIn.session.refresh_token,
        },
        message: "Akun undangan sebelumnya ditemukan. Pendaftaran dilanjutkan tanpa membuat akun duplikat.",
      });
    }

    const { data: created, error: createUserError } = await admin.auth.admin.createUser({
      email, password, email_confirm: true,
      user_metadata: { full_name: fullName, phone },
    });
    if (createUserError || !created.user) {
      return json({ error: createUserError?.message || "Gagal membuat akun. Periksa email dan coba lagi." }, 400);
    }

    const { data: reserved, error: reserveError } = await admin.from("employee_invitations")
      .update({ invited_auth_user_id: created.user.id })
      .eq("id", invitation.id).eq("status", "pending")
      .is("invited_auth_user_id", null).gt("expires_at", new Date().toISOString())
      .select("id").maybeSingle();
    if (reserveError || !reserved) {
      await admin.auth.admin.deleteUser(created.user.id);
      return json({ error: "Undangan sudah dipakai untuk membuat akun lain. Minta Owner menerbitkan undangan baru." }, 409);
    }

    const { data: signedIn, error: signInError } =
      await publicClient.auth.signInWithPassword({ email, password });
    if (signInError || !signedIn.session) {
      await admin.from("employee_invitations").update({ invited_auth_user_id: null })
        .eq("id", invitation.id).eq("invited_auth_user_id", created.user.id);
      await admin.auth.admin.deleteUser(created.user.id);
      return json({ error: "Akun dibuat tetapi sesi login gagal. Silakan coba kembali." }, 500);
    }
    return json({
      success: true,
      session: {
        access_token: signedIn.session.access_token,
        refresh_token: signedIn.session.refresh_token,
      },
      message: "Akun dibuat tanpa verifikasi email.",
    });
  }

  const bearer = (req.headers.get("Authorization") || "").match(/^Bearer\s+(.+)$/i)?.[1];
  if (!bearer) return json({ error: "Login Owner/Admin Pusat diperlukan." }, 401);
  const caller = createClient(url, anon, { global: { headers: { Authorization: "Bearer " + bearer } } });
  const { data: userData, error: userError } = await caller.auth.getUser();
  if (userError || !userData.user) return json({ error: "Sesi login tidak valid." }, 401);
  const { data: allowed, error: roleError } = await admin.rpc("akbms_is_global_admin", { check_user_id: userData.user.id });
  if (roleError) return json({ error: "Pemeriksaan hak akses gagal." }, 500);
  if (!allowed) return json({ error: "Hanya Owner atau Admin Pusat yang dapat mengirim undangan." }, 403);

  if (body?.action === "revoke") {
    const invitationId = String(body?.invitation_id || "");
    if (!/^[0-9a-f-]{36}$/i.test(invitationId)) return json({ error: "ID undangan tidak valid." }, 400);
    const { data: revoked, error: revokeError } = await admin.from("employee_invitations")
      .update({ status: "revoked" }).eq("id", invitationId).eq("status", "pending")
      .select("id").maybeSingle();
    if (revokeError) return json({ error: "Gagal mencabut undangan." }, 500);
    if (!revoked) return json({ error: "Undangan tidak ditemukan, sudah digunakan, atau sudah dicabut." }, 404);
    return json({ success: true, message: "Tautan undangan berhasil dicabut." });
  }

  if (body?.action && body.action !== "create") return json({ error: "Aksi tidak dikenal." }, 400);

  let phone: string;
  try { phone = normalizePhone(body?.phone); }
  catch (e) { return json({ error: (e as Error).message }, 400); }

  const token = randomToken();
  const tokenHash = await sha256(token);
  const now = new Date();
  const expires = new Date(now.getTime() + 7 * 24 * 60 * 60 * 1000);
  const { data: invitationId, error: createError } = await admin.rpc("akbms_create_employee_invitation", {
    p_phone: phone,
    p_token_hash: tokenHash,
    p_invited_by: userData.user.id,
    p_expires_at: expires.toISOString(),
  });
  if (createError || !invitationId) {
    return json({ error: "Gagal membuat undangan secara aman. " + (createError?.message || "") }, 500);
  }

  const inviteUrl = "https://ardyanwidodo.github.io/akbms-arjuna-kebab/AKBMS_Daftar_Karyawan.html#invite=" + encodeURIComponent(token);
  return json({
    success: true, invitation_id: invitationId, phone, invite_url: inviteUrl, expires_at: expires.toISOString(),
    message: "Undangan siap dibagikan melalui WhatsApp atau SMS. Tautan berlaku 7 hari dan hanya dapat digunakan sekali.",
  });
});
