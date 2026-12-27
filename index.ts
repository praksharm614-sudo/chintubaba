// @ts-expect-error Supabase Edge Runtime resolves HTTPS imports.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

type SupabaseEdgeRuntime = {
  env: { get(name: string): string | undefined };
  serve(handler: (request: Request) => Response | Promise<Response>): void;
};
const edgeRuntime = (globalThis as typeof globalThis & { Deno: SupabaseEdgeRuntime }).Deno;

const supabaseUrl = edgeRuntime.env.get("SUPABASE_URL") ?? "";
const anonKey = edgeRuntime.env.get("SUPABASE_ANON_KEY") ?? "";
const serviceRoleKey = edgeRuntime.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const gatewayBase = edgeRuntime.env.get("FAMAPP_GATEWAY_URL") ?? "";
const gatewayApiKey = edgeRuntime.env.get("FAMAPP_GATEWAY_API_KEY") ?? "";
const allowedOrigins = new Set((edgeRuntime.env.get("APP_ORIGINS") ?? "http://127.0.0.1:8000")
  .split(",").map((origin) => origin.trim()).filter(Boolean));

function response(body: unknown, status: number, origin: string | null) {
  const allowedOrigin = origin && allowedOrigins.has(origin) ? origin : "null";
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Access-Control-Allow-Origin": allowedOrigin,
      "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Vary": "Origin",
    },
  });
}

function gatewayUrl(path: string) {
  const base = new URL(gatewayBase);
  if (base.protocol !== "https:" && !["localhost", "127.0.0.1"].includes(base.hostname)) {
    throw new Error("Payment gateway must use HTTPS");
  }
  return new URL(path, base);
}

edgeRuntime.serve(async (request: Request) => {
  const origin = request.headers.get("origin");
  if (request.method === "OPTIONS") return response({}, 204, origin);
  if (request.method !== "POST") return response({ error: "POST required" }, 405, origin);
  if (origin && !allowedOrigins.has(origin)) return response({ error: "Origin not allowed" }, 403, origin);

  const authorization = request.headers.get("authorization");
  if (!authorization?.startsWith("Bearer ")) return response({ error: "Sign in required" }, 401, origin);
  if (!supabaseUrl || !anonKey || !serviceRoleKey) return response({ error: "Supabase function environment is incomplete" }, 503, origin);
  if (!gatewayBase || !gatewayApiKey) return response({ error: "FamApp gateway URL/API key is not configured" }, 503, origin);

  let gateway;
  try {
    gateway = gatewayUrl("/");
  } catch (error) {
    return response({ error: error instanceof Error ? error.message : "Invalid gateway URL" }, 503, origin);
  }
  if (!gateway.hostname) return response({ error: "Invalid gateway URL" }, 503, origin);

  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authorization } },
  });
  const { data: { user }, error: userError } = await userClient.auth.getUser();
  if (userError || !user) return response({ error: "Sign in required" }, 401, origin);

  let payload: { action?: string; orderId?: string };
  try {
    payload = await request.json();
  } catch {
    return response({ error: "Invalid JSON body" }, 400, origin);
  }
  if (payload.action !== "create" && payload.action !== "verify" && payload.action !== "cancel") {
    return response({ error: "Action must be create, verify, or cancel" }, 400, origin);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const headers = { "Content-Type": "application/json", "x-api-key": gatewayApiKey };

  try {
    if (payload.action === "create") {
      const gatewayResponse = await fetch(gatewayUrl("/api/orders"), {
        method: "POST",
        headers,
        body: JSON.stringify({
          amount: 69,
          uniquePaise: true,
          deviceId: user.id,
          note: "ChintuBaBa 3 month plan",
          metadata: { userId: user.id, plan: "three_months" },
        }),
      });
      const gatewayBody = await gatewayResponse.json();
      if (!gatewayResponse.ok || !gatewayBody.order) {
        return response({ error: "FamApp could not create a payment session" }, 502, origin);
      }
      const order = gatewayBody.order;
      const { error: saveError } = await admin.from("payment_orders").insert({
        user_id: user.id,
        provider_order_id: order.orderId,
        amount: order.amount,
        status: "PENDING",
        expires_at: order.expiresAt,
      });
      if (saveError) {
        await fetch(gatewayUrl(`/api/orders/${encodeURIComponent(order.orderId)}/cancel`), { method: "POST", headers });
        return response({ error: "Could not save the payment session" }, 500, origin);
      }
      return response({ orderId: order.orderId, amount: order.amount, upiLink: order.upiLink, expiresAt: order.expiresAt }, 201, origin);
    }

    const orderId = payload.orderId;
    if (!orderId || !/^FAM_[A-F0-9]{8}$/.test(orderId)) return response({ error: "Invalid payment order" }, 400, origin);
    const { data: order, error: orderError } = await admin.from("payment_orders")
      .select("provider_order_id,status,paid_until")
      .eq("provider_order_id", orderId)
      .eq("user_id", user.id)
      .maybeSingle();
    if (orderError || !order) return response({ error: "Payment order not found" }, 404, origin);
    if (order.status === "PAID") return response({ paid: true, paidUntil: order.paid_until }, 200, origin);

    if (payload.action === "cancel") {
      const cancelResponse = await fetch(gatewayUrl(`/api/orders/${encodeURIComponent(orderId)}/cancel`), { method: "POST", headers });
      if (!cancelResponse.ok) return response({ error: "FamApp could not cancel this session" }, 502, origin);
      await admin.from("payment_orders").update({ status: "CANCELLED" }).eq("provider_order_id", orderId).eq("user_id", user.id);
      return response({ cancelled: true }, 200, origin);
    }

    const statusResponse = await fetch(gatewayUrl(`/api/orders/${encodeURIComponent(orderId)}`), { headers });
    if (!statusResponse.ok) return response({ error: "FamApp could not verify payment status" }, 502, origin);
    const status = await statusResponse.json();
    if (status.status !== "PAID" || !status.paid) return response({ paid: false, status: status.status }, 200, origin);

    const { data: paidUntil, error: activationError } = await admin.rpc("activate_match_subscription", {
      p_user_id: user.id,
      p_provider_order_id: orderId,
      p_paid_at: status.paidAt ?? new Date().toISOString(),
    });
    if (activationError) return response({ error: "Payment was verified but membership activation needs support" }, 500, origin);
    return response({ paid: true, paidUntil }, 200, origin);
  } catch {
    return response({ error: "Payment gateway is unavailable" }, 502, origin);
  }
});
