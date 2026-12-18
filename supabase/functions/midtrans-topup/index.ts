import { createClient } from "npm:@supabase/supabase-js@2";
import { corsHeaders } from "npm:@supabase/supabase-js@^2/cors";

const amounts = [10000, 50000, 100000, 500000];
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const fields = "id, user_id, amount, status, checkout_url";

function json(status: number, data: Record<string, unknown>) {
  return Response.json(data, { status, headers: corsHeaders });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "Metode tidak didukung." });

  try {
    const token = req.headers.get("Authorization")?.match(/^Bearer (\S+)$/i)?.[1];
    if (!token) return json(401, { error: "Masuk kembali untuk melanjutkan." });
    const url = Deno.env.get("SUPABASE_URL")!;
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user }, error: authError } = await admin.auth.getUser(token);
    if (authError || !user) return json(401, { error: "Sesi tidak valid." });

    const input = await req.json().catch(() => null);
    if (!input || typeof input !== "object") return json(400, { error: "Permintaan tidak valid." });
    const key = Deno.env.get("MIDTRANS_SANDBOX_SERVER_KEY")?.trim();
    if (!key) return json(503, { error: "Midtrans Sandbox belum dikonfigurasi." });
    const headers = {
      Authorization: "Basic " + btoa(key + ":"),
      Accept: "application/json",
      "Content-Type": "application/json",
    };

    if (input.action === "create" && amounts.includes(input.amount)) {
      const id = crypto.randomUUID();
      const response = await fetch("https://app.sandbox.midtrans.com/snap/v1/transactions", {
        method: "POST", headers, signal: AbortSignal.timeout(15000),
        body: JSON.stringify({ transaction_details: { order_id: id, gross_amount: input.amount } }),
      });
      if (!response.ok) {
        console.error("Snap create status", response.status);
        if (response.status === 403 || response.status === 401) {
          return json(502, { error: `Midtrans Sandbox menolak akses checkout (${response.status}). Hubungi pengelola aplikasi. Saldo tidak berubah.` });
        }
        return json(502, { error: "Midtrans tidak dapat membuat pembayaran. Coba lagi." });
      }
      const payment = await response.json();
      const checkout = new URL(payment.redirect_url);
      if (checkout.origin !== "https://app.sandbox.midtrans.com") {
        return json(502, { error: "Tautan Midtrans tidak valid." });
      }
      const { data, error } = await admin.from("mobile_topup_orders").insert({
        id, user_id: user.id, amount: input.amount, checkout_url: checkout.href,
      }).select(fields).single();
      if (error) throw error;
      return json(200, { order: data });
    }

    if (input.action !== "check" || typeof input.id !== "string" || !uuid.test(input.id)) {
      return json(400, { error: "Permintaan top up tidak valid." });
    }
    const { data: order, error } = await admin.from("mobile_topup_orders").select(fields)
      .eq("id", input.id).eq("user_id", user.id).maybeSingle();
    if (error) throw error;
    if (!order) return json(404, { error: "Top up tidak ditemukan." });
    if (order.status !== "pending") return json(200, { order });

    const response = await fetch(
      "https://api.sandbox.midtrans.com/v2/" + order.id + "/status",
      { headers, signal: AbortSignal.timeout(12000) },
    );
    const status = await response.json();
    // Snap has no payment transaction to query until a payment method is selected.
    if (response.status === 404 || String(status.status_code) === "404") {
      return json(200, { order });
    }
    if (!response.ok || !["200", "201", "202"].includes(String(status.status_code))) {
      console.error("Midtrans status lookup failed", response.status);
      return json(502, { error: "Status belum dapat diperiksa. Cek kembali pesanan ini tanpa membuat pembayaran baru." });
    }
    const paid = status.transaction_status === "settlement" ||
      (status.transaction_status === "capture" && status.fraud_status === "accept");
    if (paid) {
      if (status.order_id !== order.id || String(status.currency).toUpperCase() !== "IDR" ||
          Number(status.gross_amount) !== order.amount) {
        return json(409, { error: "Data pembayaran tidak cocok dengan pesanan." });
      }
      const { data: result, error: creditError } = await admin.rpc("mobile_credit_midtrans_topup", { p_order: order.id });
      if (creditError || result !== "credited") throw creditError ?? new Error("Credit not confirmed");
      return json(200, { order: { ...order, status: "credited" } });
    }
    if (["deny", "cancel", "expire", "failure"].includes(status.transaction_status)) {
      const { data, error: updateError } = await admin.from("mobile_topup_orders")
        .update({ status: "failed" }).eq("id", order.id).eq("status", "pending")
        .select(fields).maybeSingle();
      if (updateError) throw updateError;
      if (data) return json(200, { order: data });
      const { data: latest, error: readError } = await admin.from("mobile_topup_orders")
        .select(fields).eq("id", order.id).single();
      if (readError) throw readError;
      return json(200, { order: latest });
    }
    return json(200, { order });
  } catch (error) {
    console.error("Midtrans topup failed", error instanceof Error ? error.name : "DatabaseError");
    return json(502, { error: "Top up belum bisa diproses. Coba periksa kembali." });
  }
});
