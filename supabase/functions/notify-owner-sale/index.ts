import { createClient } from "https://esm.sh/@supabase/supabase-js@2.105.0";
import webpush from "npm:web-push@3.6.7";

const allowedOrigins = new Set([
  "https://www.twinnie.store",
  "https://twinnie.store",
  "https://twinnie-git-main-goblinprime.vercel.app",
  "https://twinnie-orpin.vercel.app",
  "https://twinnie-q26risc44-goblinprime.vercel.app",
  "https://twinnie-git-feature-pwa-install-owner-sale-n-796fa7-goblinprime.vercel.app",
]);
const corsFor = (origin: string | null) => ({
  "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : "https://twinnie-orpin.vercel.app",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Vary": "Origin",
});
const json = (body: unknown, status = 200, origin: string | null = null) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsFor(origin), "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  const origin = req.headers.get("origin");
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsFor(origin) });
  if (!origin || !allowedOrigins.has(origin)) return json({ error: "Origin not allowed" }, 403, origin);

  const publicKey = Deno.env.get("VAPID_PUBLIC_KEY");
  const privateKey = Deno.env.get("VAPID_PRIVATE_KEY");
  if (req.method === "GET") {
    if (!publicKey) return json({ error: "Push notifications are not configured yet." }, 503, origin);
    return json({ publicKey }, 200, origin);
  }
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405, origin);
  if (!publicKey || !privateKey) return json({ error: "Push notifications are not configured yet." }, 503, origin);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) return json({ error: "Authentication required" }, 401, origin);
    const url = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const callerClient = createClient(url, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user: caller }, error: authError } = await callerClient.auth.getUser();
    if (authError || !caller) return json({ error: "Invalid session" }, 401, origin);

    const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: profile, error: profileError } = await admin.from("profiles").select("role").eq("id", caller.id).single();
    if (profileError || profile?.role !== "cashier") return json({ error: "Only a cashier sale can trigger this alert." }, 403, origin);

    const { saleId } = await req.json();
    if (typeof saleId !== "string" || saleId.length > 100) return json({ error: "Invalid sale reference" }, 400, origin);
    const { data: row, error: stateError } = await admin.from("erp_state").select("payload").eq("id", 1).single();
    if (stateError) throw stateError;
    const sale = (row.payload?.sales || []).find((entry: Record<string, unknown>) => entry.id === saleId);
    if (!sale || sale.sellerId !== caller.id) return json({ error: "Sale not found for this cashier." }, 404, origin);

    const { error: dedupeError } = await admin.from("owner_sale_push_events").insert({ sale_id: saleId });
    if (dedupeError) {
      if (dedupeError.code === "23505") return json({ sent: 0, alreadySent: true }, 200, origin);
      throw dedupeError;
    }

    const { data: owners, error: ownersError } = await admin.from("profiles").select("id").eq("role", "owner");
    if (ownersError) throw ownersError;
    const ownerIds = (owners || []).map((owner: { id: string }) => owner.id);
    if (!ownerIds.length) return json({ sent: 0 }, 200, origin);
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
    return json({ sent }, 200, origin);
  } catch (error) {
    console.error("Sale notification error", error);
    return json({ error: error instanceof Error ? error.message : "Unexpected error" }, 500, origin);
  }
});
