// razorpay-verify-payment: verifies Razorpay Checkout HMAC-SHA256 signature and activates Bucks Pro.
//
// Deploy:  supabase functions deploy razorpay-verify-payment --no-verify-jwt
// Secrets: RAZORPAY_KEY_SECRET
//          SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (injected automatically)
//          Optional FIREBASE_PROJECT_ID (defaults to gen-lang-client-0213345088)
//
// Accepts POST { order_id, payment_id, signature } with Authorization: Bearer <firebase-id-token>.

type Jwk = JsonWebKey & { kid?: string };

const RZP_KEY_SECRET = (Deno.env.get("RAZORPAY_KEY_SECRET") ?? "").trim();
const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
const SERVICE_KEY = (Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "").trim();
const PROJECT_ID = (Deno.env.get("FIREBASE_PROJECT_ID") || "gen-lang-client-0213345088").trim();
const JWKS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";

const enc = new TextEncoder();
const hex = (buf: ArrayBuffer) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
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

async function verifyRazorpaySignature(orderId: string, paymentId: string, signature: string): Promise<boolean> {
  const key = await crypto.subtle.importKey("raw", enc.encode(RZP_KEY_SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const want = hex(await crypto.subtle.sign("HMAC", key, enc.encode(`${orderId}|${paymentId}`)));
  const got = signature.trim().toLowerCase();
  if (got.length !== want.length) return false;
  let diff = 0;
  for (let i = 0; i < want.length; i++) diff |= want.charCodeAt(i) ^ got.charCodeAt(i);
  return diff === 0;
}

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  if (!RZP_KEY_SECRET) return json({ error: "RAZORPAY_KEY_SECRET is not configured." }, 503);
  try {
    const auth = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
    const fb = auth || (req.headers.get("x-firebase-token") ?? "").trim();
    if (!fb) return json({ error: "missing token" }, 401);
    const uid = await verifyFirebaseToken(fb);

    const { order_id, payment_id, signature } = await req.json() as {
      order_id?: string; payment_id?: string; signature?: string;
    };
    if (!order_id || !payment_id || !signature) return json({ error: "order_id, payment_id, and signature are required" }, 400);

    if (!(await verifyRazorpaySignature(order_id, payment_id, signature))) {
      return json({ error: "Payment signature verification failed." }, 400);
    }

    const restHeaders = { apikey: SERVICE_KEY, Authorization: `Bearer ${SERVICE_KEY}`, "Content-Type": "application/json" };

    // Confirm the order belongs to the caller.
    const pRes = await fetch(`${SUPABASE_URL}/rest/v1/profiles?auth_uid=eq.${encodeURIComponent(uid)}&select=id&limit=1`, { headers: restHeaders });
    const me = ((await pRes.json()) as Array<{ id: string }>)[0];
    if (!me) return json({ error: "profile not found" }, 403);

    const oRes = await fetch(`${SUPABASE_URL}/rest/v1/pro_orders?order_id=eq.${encodeURIComponent(order_id)}&select=order_id,profile_id,plan_code,status&limit=1`, { headers: restHeaders });
    const order = ((await oRes.json()) as Array<{ order_id: string; profile_id: string; plan_code: string; status: string }>)[0];
    if (!order || order.profile_id !== me.id) return json({ error: "order not found" }, 404);

    // Idempotently activate / extend the user's Pro membership.
    const actRes = await fetch(`${SUPABASE_URL}/rest/v1/rpc/pro_activate_order`, {
      method: "POST",
      headers: restHeaders,
      body: JSON.stringify({ p_order_id: order_id, p_payment_id: payment_id, p_signature: signature }),
    });
    const actText = await actRes.text();
    if (!actRes.ok) return json({ error: `Could not activate Pro: ${actText}` }, 500);
    const result = actText ? JSON.parse(actText) : {};

    return json({ ok: true, ...result });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : "verify-payment error" }, 401);
  }
});
