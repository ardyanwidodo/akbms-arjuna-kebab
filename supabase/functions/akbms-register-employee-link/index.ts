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
function hex(bytes: Uint8Array) { return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join(""); }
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

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Format permintaan tidak valid." }, 400); }
  const token = String(body?.token || "").trim().toLowerCase();
  const email = String(body?.email || "").trim().toLowerCase();
  const password = String(body?.password || "");
  const name = String(body?.name || "").trim();
  const phone = String(body?.phone || "").trim();
  if (!/^[a-f0-9]{64}$/.test(token)) return json({ error: "Tautan undangan tidak valid." }, 400);
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ error: "Email tidak valid." }, 400);
  if (password.length < 8 || password.length > 72) return json({ error: "Password harus 8–72 karakter." }, 400);
  if (name.length < 2 || name.length > 120) return json({ error: "Nama tidak valid." }, 400);
  if (phone.length < 8 || phone.length > 30) return json({ error: "Nomor telepon tidak valid." }, 400);

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const claimId = crypto.randomUUID();
  const tokenHash = await sha256(token);
  const { data: invitationId, error: claimError } = await admin.rpc("akbms_claim_employee_invitation_token", {
    p_email: email, p_token_hash: tokenHash, p_claim_id: claimId
  });
  if (claimError || !invitationId) return json({ error: "Tautan tidak cocok dengan email, sudah kedaluwarsa, atau sudah pernah digunakan." }, 400);

  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email, password, email_confirm: true,
    user_metadata: { full_name: name, phone, invited_for: "akbms_employee" }
  });
  if (createError || !created.user) {
    await admin.rpc("akbms_release_employee_invitation_claim", { p_invitation_id: invitationId, p_claim_id: claimId });
    return json({ error: createError?.message || "Pembuatan akun gagal." }, 409);
  }

  const { data: finalized, error: finalizeError } = await admin.rpc("akbms_finalize_employee_invitation_token", {
    p_invitation_id: invitationId, p_claim_id: claimId, p_auth_user_id: created.user.id
  });
  if (finalizeError || !finalized) {
    // Roll back the newly-created Auth user. If deletion itself fails, retain
    // the claim and return an explicit recovery message rather than releasing
    // the invitation and inviting a second registration attempt.
    const { error: deleteError } = await admin.auth.admin.deleteUser(created.user.id);
    if (deleteError) {
      console.error("Employee invitation rollback failed; Auth user requires admin review.", {
        userId: created.user.id,
        invitationId,
        deleteError: deleteError.message
      });
      return json({
        error: "Akun berhasil dibuat tetapi belum tertaut ke undangan. Jangan ulangi pendaftaran; hubungi Owner untuk pemulihan akun."
      }, 500);
    }
    await admin.rpc("akbms_release_employee_invitation_claim", { p_invitation_id: invitationId, p_claim_id: claimId });
    return json({ error: "Akun belum dapat ditautkan ke undangan. Silakan coba lagi atau hubungi Owner." }, 500);
  }

  return json({ success: true, message: "Akun berhasil dibuat tanpa verifikasi email. Masuk menggunakan email dan password untuk melengkapi data serta mengunggah KTP." });
});
