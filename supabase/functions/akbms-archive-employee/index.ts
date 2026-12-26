import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      ...cors,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "Pragma": "no-cache",
    },
  });

const uuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") || "";
  if (!/^Bearer\s+\S+$/i.test(authorization)) {
    return json({ error: "Login diperlukan." }, 401);
  }

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anonKey || !serviceRoleKey) {
    return json({ error: "Konfigurasi layanan belum lengkap." }, 500);
  }

  const callerClient = createClient(url, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const adminClient = createClient(url, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });

  const { data: userData, error: userError } = await callerClient.auth.getUser();
  if (userError || !userData.user) {
    return json({ error: "Sesi login tidak valid." }, 401);
  }

  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Format permintaan tidak valid." }, 400);
  }

  const input = body as Record<string, unknown>;
  const employeeId = typeof input.employee_id === "string" ? input.employee_id : "";
  const reason = typeof input.reason === "string" ? input.reason.trim() : "";
  const requestId = typeof input.request_id === "string" ? input.request_id : "";

  if (!uuidPattern.test(employeeId)) {
    return json({ error: "ID karyawan tidak valid." }, 400);
  }
  if (!reason || reason.length > 500) {
    return json({ error: "Alasan wajib diisi (maksimal 500 karakter)." }, 400);
  }
  if (!uuidPattern.test(requestId)) {
    return json({ error: "ID permintaan wajib berupa UUID agar proses dapat dicoba ulang dengan aman." }, 400);
  }

  // The database derives the actor from this caller's JWT and enforces Owner-only access.
  const { data: result, error: rpcError } = await callerClient.rpc(
    "akbms_offboard_employee",
    {
      p_employee_id: employeeId,
      p_reason: reason,
      p_request_id: requestId,
    },
  );

  if (rpcError) {
    const denied = /hanya Owner aktif|akun Owner tidak dapat/i.test(rpcError.message || "");
    return json(
      { error: rpcError.message || "Penonaktifan database gagal." },
      denied ? 403 : 400,
    );
  }

  const outcome = result as {
    success?: boolean;
    already_offboarded?: boolean;
    audit_id?: string | null;
    auth_user_id?: string | null;
  } | null;

  if (!outcome?.success) {
    return json({ error: "Database tidak mengonfirmasi penonaktifan." }, 500);
  }

  const targetAuthUserId = outcome.auth_user_id || null;
  if (!targetAuthUserId) {
    return json({
      success: true,
      database_offboarded: true,
      auth_banned: null,
      already_offboarded: outcome.already_offboarded === true,
      audit_id: outcome.audit_id || null,
      request_id: requestId,
    });
  }

  // Ban only after the transactional database changes have committed.
  // If this step fails, the database role/profile gates already deny access.
  const { error: banError } = await adminClient.auth.admin.updateUserById(
    targetAuthUserId,
    { ban_duration: "876000h" },
  );

  if (banError) {
    return json({
      success: true,
      database_offboarded: true,
      auth_banned: false,
      retryable: true,
      already_offboarded: outcome.already_offboarded === true,
      audit_id: outcome.audit_id || null,
      request_id: requestId,
      message: "Akses database sudah dinonaktifkan, tetapi pemblokiran login Auth belum berhasil. Ulangi permintaan dengan request_id yang sama.",
    }, 202);
  }

  return json({
    success: true,
    database_offboarded: true,
    auth_banned: true,
    already_offboarded: outcome.already_offboarded === true,
    audit_id: outcome.audit_id || null,
    request_id: requestId,
    message: "Akses database dan login Auth telah dinonaktifkan. Token akses yang sudah terbit dapat tetap berlaku sampai kedaluwarsa, tetapi pemeriksaan hak akses AKBMS menolak akun nonaktif.",
  });
});
