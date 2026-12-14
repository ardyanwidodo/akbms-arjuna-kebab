import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  const out = (value: unknown, status = 200) =>
    new Response(JSON.stringify(value), {
      status,
      headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
    });

  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return out({ error: "Method not allowed" }, 405);

  try {
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    if (!token) return out({ error: "Login diperlukan." }, 401);

    const url = Deno.env.get("SUPABASE_URL");
    const anon = Deno.env.get("SUPABASE_ANON_KEY");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anon || !service) return out({ error: "Konfigurasi server belum lengkap." }, 500);

    const caller = createClient(url, anon, {
      global: { headers: { Authorization: "Bearer " + token } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const admin = createClient(url, service, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: userData, error: userError } = await caller.auth.getUser();
    if (userError || !userData.user) return out({ error: "Sesi login tidak valid." }, 401);

    let body: any;
    try { body = await req.json(); } catch { return out({ error: "Permintaan tidak valid." }, 400); }

    const employeeId = body?.employee_id;
    const authUserId = body?.auth_user_id;
    const branchId = body?.branch_id || null;
    const role = body?.role;
    if (!employeeId || !authUserId || !["employee", "branch_manager", "central_admin", "admin"].includes(role)) {
      return out({ error: "Pilih karyawan, akun aktif, dan peran yang valid." }, 400);
    }
    if ((role === "admin" || role === "central_admin") && branchId !== null) {
      return out({ error: "Admin operasional memiliki akses global tanpa penempatan outlet." }, 400);
    }
    if (role === "employee" && !branchId) {
      return out({ error: "Karyawan harus ditempatkan pada outlet." }, 400);
    }

    const { data, error } = await admin.rpc("akbms_link_employee_account_atomic", {
      p_actor_user_id: userData.user.id,
      p_employee_id: employeeId,
      p_auth_user_id: authUserId,
      p_branch_id: branchId,
      p_role: role,
    });
    if (error) {
      console.error("Atomic employee account link failed", error);
      return out({ error: error.message || "Gagal menghubungkan akun." }, 400);
    }
    return out(data || { success: true });
  } catch (error) {
    console.error("Unexpected employee account link error", error);
    return out({ error: error instanceof Error ? error.message : "Kesalahan server." }, 500);
  }
});
