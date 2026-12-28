// razorpay-create-order: creates a verified Razorpay Order for Bucks Pro account onboarding.
//
// Deploy:  supabase functions deploy razorpay-create-order --no-verify-jwt
// Secrets: RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET
//          SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (injected automatically)
//          Optional FIREBASE_PROJECT_ID (defaults to gen-lang-client-0213345088)
//
// Accepts POST { plan_code: "PRO_1M" | "PRO_3M" | "PRO_6M" | "PRO_12M" } with Authorization: Bearer <firebase-id-token>.
// Always reads the authoritative price from public.pro_plans — never trusts a client amount.

type Jwk = JsonWebKey & { kid?: string };

const RZP_KEY_ID = (Deno.env.get("RAZORPAY_KEY_ID") ?? "").trim();
const RZP_KEY_SECRET = (Deno.env.get("RAZORPAY_KEY_SECRET") ?? "").trim();
const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
const SERVICE_KEY = (Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "").trim();
const PROJECT_ID = (Deno.env.get("FIREBASE_PROJECT_ID") || "gen-lang-client-0213345088").trim();
const JWKS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";

const enc = new TextEncoder();
const b64uDecode = (s: string): Uint8Array => {
  const pad = s.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(s.length / 4) * 4, "=");
  const bin = atob(pad);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
};

let jwksCache: { at: number; keys: Jwk[] } | null = null;
async function getJwks(): Promise<Jwk[]> {
  if (jwksCache && Date.now() - jwksCache.at < 3600_000) return jwksCache.keys;
  const r = await fetch(JWKS_URL);
  if (!r.ok) throw new Error("jwks fetch failed");
  const data = await r.json() as { keys: Jwk[] };
  jwksCache = { at: Date.now(), keys: data.keys ?? [] };
  return jwksCache.keys;
}

async function verifyFirebaseToken(token: string): Promise<string> {
  const parts = token.split(".");
  if (parts.length !== 3) throw new Error("invalid jwt");
  const header = JSON.parse(new TextDecoder().decode(b64uDecode(parts[0]))) as { kid?: string; alg?: string };
  const payload = JSON.parse(new TextDecoder().decode(b64uDecode(parts[1]))) as { aud?: string; iss?: string; sub?: string; exp?: number };
  if (header.alg !== "RS256" || !header.kid) throw new Error("bad alg");
  if (payload.aud !== PROJECT_ID || payload.iss !== `https://securetoken.google.com/${PROJECT_ID}`) throw new Error("bad issuer/aud");
  if (!payload.sub || !payload.exp || payload.exp * 1000 < Date.now() - 60_000) throw new Error("token expired");
  const jwk = (await getJwks()).find((k) => k.kid === header.kid);
  if (!jwk) throw new Error("unknown signing key");
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64uDecode(parts[2]), enc.encode(`${parts[0]}.${parts[1]}`));
  if (!ok) throw new Error("bad signature");
  return payload.sub;
}

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  if (!RZP_KEY_ID || !RZP_KEY_SECRET) {
    return json({ error: "Razorpay gateway is not configured yet (set RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET)." }, 503);
  }
  try {
    const auth = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
    const fb = auth || (req.headers.get("x-firebase-token") ?? "").trim();
    if (!fb) return json({ error: "missing token" }, 401);
    const uid = await verifyFirebaseToken(fb);

    const { plan_code } = await req.json() as { plan_code?: string };
    if (!plan_code || typeof plan_code !== "string") return json({ error: "plan_code required" }, 400);

    const restHeaders = { apikey: SERVICE_KEY, Authorization: `Bearer ${SERVICE_KEY}`, "Content-Type": "application/json" };

    // Resolve Bucks profile by Firebase auth_uid.
    const pRes = await fetch(`${SUPABASE_URL}/rest/v1/profiles?auth_uid=eq.${encodeURIComponent(uid)}&select=id,name,short_code&limit=1`, { headers: restHeaders });
    const profiles = (await pRes.json()) as Array<{ id: string; name: string; short_code: string }>;
    const me = profiles[0];
    if (!me) return json({ error: "profile not found" }, 403);

    // Optional contact phone for Razorpay prefill.
    const privRes = await fetch(`${SUPABASE_URL}/rest/v1/profile_private?profile_id=eq.${encodeURIComponent(me.id)}&select=phone&limit=1`, { headers: restHeaders });
    const privs = (await privRes.json().catch(() => [])) as Array<{ phone?: string }>;
    const phone = privs[0]?.phone ?? "";

    // Authoritative price from public.pro_plans.
    const plRes = await fetch(`${SUPABASE_URL}/rest/v1/pro_plans?code=eq.${encodeURIComponent(plan_code)}&active=eq.true&select=code,label,months,price_paise&limit=1`, { headers: restHeaders });
    const plans = (await plRes.json()) as Array<{ code: string; label: string; months: number; price_paise: number }>;
    const plan = plans[0];
    if (!plan) return json({ error: "invalid plan" }, 404);

    // Create Razorpay order.
    const receipt = `pro_${me.short_code}_${Date.now()}`.slice(0, 40);
    const rzpAuth = btoa(`${RZP_KEY_ID}:${RZP_KEY_SECRET}`);
    const rzpRes = await fetch("https://api.razorpay.com/v1/orders", {
      method: "POST",
      headers: { Authorization: `Basic ${rzpAuth}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        amount: plan.price_paise,
        currency: "INR",
        receipt,
        notes: {
          purpose: "BUCKS_PRO",
          profile_id: me.id,
          plan_code: plan.code,
          bucks_id: me.short_code,
        },
      }),
    });
    const rzpBody = await rzpRes.text();
    if (!rzpRes.ok) {
      return json({ error: `Razorpay order failed (${rzpRes.status}). Please try again.` }, 502);
    }
    const order = JSON.parse(rzpBody) as { id: string; amount: number; currency: string };

    // Record the order in public.pro_orders so verification & webhook match strictly.
    const insRes = await fetch(`${SUPABASE_URL}/rest/v1/pro_orders`, {
      method: "POST",
      headers: { ...restHeaders, Prefer: "return=minimal" },
      body: JSON.stringify({
        order_id: order.id,
        profile_id: me.id,
        plan_code: plan.code,
        amount_paise: order.amount,
        currency: order.currency,
        status: "CREATED",
      }),
    });
    if (!insRes.ok) {
      return json({ error: "Could not save order record." }, 500);
    }

    return json({
      order_id: order.id,
      key_id: RZP_KEY_ID,
      amount_paise: order.amount,
      currency: order.currency,
      plan_code: plan.code,
      plan_label: plan.label,
      months: plan.months,
      name: me.name || "Bucks user",
      phone,
    });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : "create-order error" }, 401);
  }
});
