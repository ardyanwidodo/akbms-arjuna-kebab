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
    if (!url || !anon || !service) {
      console.error("Missing Supabase function environment configuration");
      return out({ error: "Konfigurasi server belum lengkap. Hubungi Owner." }, 500);
    }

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
    const branchId = body?.branch_id || null;
    const role = body?.role;
    if (!employeeId || !["employee", "branch_manager", "central_admin", "admin"].includes(role)) {
      return out({ error: "Karyawan dan peran wajib dipilih." }, 400);
    }
    if (role === "admin" && branchId !== null) {
      return out({ error: "Admin operasional memiliki akses global tanpa penempatan outlet." }, 400);
    }

    const { data, error } = await admin.rpc("akbms_apply_employee_assignment", {
      p_actor_user_id: userData.user.id,
      p_employee_id: employeeId,
      p_branch_id: branchId,
      p_role: role,
    });
    if (error) {
      console.error("Atomic employee assignment failed", error);
      return out({ error: error.message || "Gagal menyimpan penugasan." }, 400);
    }
    return out(data || { success: true });
  } catch (error) {
    console.error("Unexpected assignment function error", error);
    const message = error instanceof Error ? error.message : String(error);
    return out({ error: "Kesalahan server saat menyimpan penugasan: " + message }, 500);
  }
});
