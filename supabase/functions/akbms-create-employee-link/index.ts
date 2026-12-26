import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "https://ardyanwidodo.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin"
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });

function hex(bytes: Uint8Array) {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}
async function sha256(value: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return hex(new Uint8Array(digest));
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.headers.get("origin") && req.headers.get("origin") !== "https://ardyanwidodo.github.io") {
    return json({ error: "Origin tidak diizinkan." }, 403);
  }
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const bearer = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  if (!bearer) return json({ error: "Login Owner/Admin Pusat diperlukan." }, 401);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const caller = createClient(url, anon, { global: { headers: { Authorization: "Bearer " + bearer } } });
  const admin = createClient(url, service);

  const { data: auth, error: authError } = await caller.auth.getUser();
  if (authError || !auth.user) return json({ error: "Sesi login tidak valid." }, 401);
  // Role membership alone is insufficient: disabled accounts must not issue invites.
  const { data: profile, error: profileError } = await admin
    .from("profiles")
    .select("is_active")
    .eq("id", auth.user.id)
    .maybeSingle();
  if (profileError) return json({ error: "Status akun gagal diperiksa." }, 500);
  if (!profile?.is_active) return json({ error: "Akun tidak aktif dan tidak dapat membuat undangan." }, 403);

  const { data: allowed, error: roleError } = await admin.rpc("akbms_is_global_admin", { check_user_id: auth.user.id });
  if (roleError) return json({ error: "Pemeriksaan hak akses gagal." }, 500);
  if (!allowed) return json({ error: "Hanya Owner atau Admin Pusat yang dapat membuat tautan." }, 403);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Format permintaan tidak valid." }, 400); }
  const email = String(body?.email || "").trim().toLowerCase();
  const phone = String(body?.phone || "").trim();
  const invitedName = String(body?.name || "").trim();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ error: "Email tidak valid." }, 400);
  if (phone.length < 8 || phone.length > 30) return json({ error: "Nomor WhatsApp tidak valid." }, 400);
  if (invitedName.length < 2 || invitedName.length > 120) return json({ error: "Nama calon karyawan tidak valid." }, 400);

  const { data: existingEmployee, error: employeeLookupError } = await admin.rpc(
    "akbms_employee_email_exists",
    { p_email: email }
  );
  if (employeeLookupError) return json({ error: "Gagal memeriksa data karyawan yang sudah ada." }, 500);
  if (existingEmployee) {
    return json({
      error: "Email ini sudah tercatat sebagai data karyawan. Gunakan Data Master untuk menghubungkan akun yang sudah ada, bukan membuat pendaftaran baru."
    }, 409);
  }

  const { data: exists, error: existsError } = await admin.rpc("akbms_auth_email_exists", { p_email: email });
  if (existsError) return json({ error: "Gagal memeriksa akun yang sudah ada." }, 500);
  if (exists) return json({ error: "Email ini sudah memiliki akun autentikasi. Akun lama tidak diubah; gunakan proses penetapan akun yang sudah ada." }, 409);

  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const token = hex(bytes);
  const tokenHash = await sha256(token);
  const now = new Date();
  const expires = new Date(now.getTime() + 7 * 24 * 60 * 60 * 1000).toISOString();

  const { error: saveError } = await admin.from("employee_invitations").upsert({
    email, phone, invited_name: invitedName, invited_by: auth.user.id,
    invited_auth_user_id: null, status: "pending", created_at: now.toISOString(),
    expires_at: expires, accepted_at: null, token_hash: tokenHash,
    token_claim_id: null, token_claimed_at: null
  }, { onConflict: "email" });
  if (saveError) return json({ error: "Gagal menyimpan undangan." }, 500);

  const link = "https://ardyanwidodo.github.io/akbms-arjuna-kebab/AKBMS_Daftar_Karyawan_Token.html#token=" + token;
  return json({ success: true, email, phone, expires_at: expires, registration_link: link,
    message: "Tautan berhasil dibuat. Kirim melalui WhatsApp atau SMS. Tautan berlaku 7 hari dan hanya dapat dipakai sekali." });
});
