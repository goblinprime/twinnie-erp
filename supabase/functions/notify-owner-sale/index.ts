import { createClient } from "https://esm.sh/@supabase/supabase-js@2.105.0";
import webpush from "npm:web-push@3.6.7";

const allowedOrigin = "https://twinnie-orpin.vercel.app";
const cors = {
  "Access-Control-Allow-Origin": allowedOrigin,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Vary": "Origin",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.headers.get("origin") !== allowedOrigin) return json({ error: "Origin not allowed" }, 403);

  const publicKey = Deno.env.get("VAPID_PUBLIC_KEY");
  const privateKey = Deno.env.get("VAPID_PRIVATE_KEY");
  if (req.method === "GET") {
    if (!publicKey) return json({ error: "Push notifications are not configured yet." }, 503);
    return json({ publicKey });
  }
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  if (!publicKey || !privateKey) return json({ error: "Push notifications are not configured yet." }, 503);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) return json({ error: "Authentication required" }, 401);
    const url = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const callerClient = createClient(url, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user: caller }, error: authError } = await callerClient.auth.getUser();
    if (authError || !caller) return json({ error: "Invalid session" }, 401);

    const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: profile, error: profileError } = await admin.from("profiles").select("role").eq("id", caller.id).single();
    if (profileError || profile?.role !== "cashier") return json({ error: "Only a cashier sale can trigger this alert." }, 403);

    const { saleId } = await req.json();
    if (typeof saleId !== "string" || saleId.length > 100) return json({ error: "Invalid sale reference" }, 400);
    const { data: row, error: stateError } = await admin.from("erp_state").select("payload").eq("id", 1).single();
    if (stateError) throw stateError;
    const sale = (row.payload?.sales || []).find((entry: Record<string, unknown>) => entry.id === saleId);
    if (!sale || sale.sellerId !== caller.id) return json({ error: "Sale not found for this cashier." }, 404);

    const { data: owners, error: ownersError } = await admin.from("profiles").select("id").eq("role", "owner");
    if (ownersError) throw ownersError;
    const ownerIds = (owners || []).map((owner: { id: string }) => owner.id);
    if (!ownerIds.length) return json({ sent: 0 });
    const { data: subscriptions, error: subscriptionsError } = await admin
      .from("owner_push_subscriptions").select("id, endpoint, p256dh, auth").in("user_id", ownerIds);
    if (subscriptionsError) throw subscriptionsError;

    webpush.setVapidDetails("mailto:owner@twinnie.com", publicKey, privateKey);
    const payload = JSON.stringify({
      title: "Twinie • Mauzo mapya",
      body: `${sale.name} • ${sale.qty} ${sale.type} • TZS ${Number(sale.total).toLocaleString("en-US")}`,
      url: "/#home",
      tag: `sale-${sale.id}`,
    });
    let sent = 0;
    const expired: string[] = [];
    await Promise.all((subscriptions || []).map(async (sub: { id: string; endpoint: string; p256dh: string; auth: string }) => {
      try {
        await webpush.sendNotification({ endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } }, payload);
        sent++;
      } catch (error) {
        const status = (error as { statusCode?: number }).statusCode;
        if (status === 404 || status === 410) expired.push(sub.id);
        else console.error("Push delivery failed", status, error);
      }
    }));
    if (expired.length) await admin.from("owner_push_subscriptions").delete().in("id", expired);
    return json({ sent });
  } catch (error) {
    console.error("Sale notification error", error);
    return json({ error: error instanceof Error ? error.message : "Unexpected error" }, 500);
  }
});
