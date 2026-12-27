// Bucks "call-token": mints short-lived LiveKit room JWTs for authorized 1:1 audio/video calls.
//
// Deploy:  supabase functions deploy call-token --no-verify-jwt
// Secrets: LIVEKIT_URL (e.g. wss://livekit.yourdomain.com), LIVEKIT_API_KEY, LIVEKIT_API_SECRET
//          SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (injected automatically by Supabase)
//          Optional FIREBASE_PROJECT_ID (defaults to gen-lang-client-0213345088)
//
// Accepts POST { call_id?: string, room_id?: string } with Header `Authorization: Bearer <firebase-id-token>`.
// Verifies the caller's Firebase ID token, confirms membership/state (1:1 calls or multi-party call_rooms),
// then returns { url, token, room, kind, role }.

type Jwk = JsonWebKey & { kid?: string };

const LIVEKIT_URL = (Deno.env.get("LIVEKIT_URL") ?? "").trim();
const LIVEKIT_API_KEY = (Deno.env.get("LIVEKIT_API_KEY") ?? "").trim();
const LIVEKIT_API_SECRET = (Deno.env.get("LIVEKIT_API_SECRET") ?? "").trim();
const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
const SERVICE_KEY = (Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "").trim();
const JWKS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";
const PROJECT_ID = (Deno.env.get("FIREBASE_PROJECT_ID") || "gen-lang-client-0213345088").trim();

const enc = new TextEncoder();
const b64u = (buf: Uint8Array | ArrayBuffer): string => {
  const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};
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

async function verifyFirebaseToken(token: string): Promise<{ uid: string; sub: string }> {
  const parts = token.split(".");
  if (parts.length !== 3) throw new Error("invalid jwt");
  const header = JSON.parse(new TextDecoder().decode(b64uDecode(parts[0]))) as { kid?: string; alg?: string };
  const payload = JSON.parse(new TextDecoder().decode(b64uDecode(parts[1]))) as { aud?: string; iss?: string; sub?: string; exp?: number };
  if (header.alg !== "RS256" || !header.kid) throw new Error("bad alg");
  if (payload.aud !== PROJECT_ID || payload.iss !== `https://securetoken.google.com/${PROJECT_ID}`) throw new Error("bad issuer/aud");
  if (!payload.sub || !payload.exp || payload.exp * 1000 < Date.now() - 60_000) throw new Error("token expired");
  const keys = await getJwks();
  const jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new Error("unknown signing key");
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64uDecode(parts[2]), enc.encode(`${parts[0]}.${parts[1]}`));
  if (!ok) throw new Error("bad signature");
  return { uid: payload.sub, sub: payload.sub };
}

async function signLiveKitJwt(
  identity: string,
  name: string,
  room: string,
  opts: { canPublish?: boolean; roomAdmin?: boolean } = {}
): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "HS256", typ: "JWT" };
  const payload = {
    iss: LIVEKIT_API_KEY,
    sub: identity,
    name,
    nbf: now - 5,
    exp: now + 900, // 15 minutes
    video: {
      roomJoin: true,
      room,
      canPublish: opts.canPublish ?? true,
      canSubscribe: true,
      canPublishData: true,
      ...(opts.roomAdmin ? { roomAdmin: true } : {}),
    },
  };
  const body = `${b64u(enc.encode(JSON.stringify(header)))}.${b64u(enc.encode(JSON.stringify(payload)))}`;
  const key = await crypto.subtle.importKey("raw", enc.encode(LIVEKIT_API_SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(body));
  return `${body}.${b64u(sig)}`;
}

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  if (!LIVEKIT_URL || !LIVEKIT_API_KEY || !LIVEKIT_API_SECRET) {
    return json({ error: "Calling server is not configured yet (set LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET)." }, 503);
  }
  try {
    const auth = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
    const fb = auth || (req.headers.get("x-firebase-token") ?? "").trim();
    if (!fb) return json({ error: "missing token" }, 401);
    const { uid } = await verifyFirebaseToken(fb);

    const { call_id, room_id } = await req.json() as { call_id?: string; room_id?: string };
    if ((!call_id || typeof call_id !== "string") && (!room_id || typeof room_id !== "string")) {
      return json({ error: "call_id or room_id required" }, 400);
    }

    const restHeaders = { apikey: SERVICE_KEY, Authorization: `Bearer ${SERVICE_KEY}` };
    const pRes = await fetch(`${SUPABASE_URL}/rest/v1/profiles?auth_uid=eq.${encodeURIComponent(uid)}&select=id,name&limit=1`, { headers: restHeaders });
    const profiles = (await pRes.json()) as Array<{ id: string; name: string }>;
    const me = profiles[0];
    if (!me) return json({ error: "profile not found" }, 403);

    if (room_id && typeof room_id === "string") {
      const rRes = await fetch(`${SUPABASE_URL}/rest/v1/call_rooms?id=eq.${encodeURIComponent(room_id)}&select=id,host_id,room_name,kind,status,waiting_room&limit=1`, { headers: restHeaders });
      const rooms = (await rRes.json()) as Array<{ id: string; host_id: string; room_name: string; kind: string; status: string; waiting_room: boolean }>;
      const rm = rooms[0];
      if (!rm) return json({ error: "call room not found" }, 404);
      if (rm.status === "ENDED") return json({ error: "call has ended" }, 409);

      const cpRes = await fetch(`${SUPABASE_URL}/rest/v1/call_participants?room_id=eq.${encodeURIComponent(room_id)}&profile_id=eq.${encodeURIComponent(me.id)}&select=role,state&limit=1`, { headers: restHeaders });
      const cps = (await cpRes.json()) as Array<{ role: string; state: string }>;
      const cp = cps[0];
      const isHost = rm.host_id === me.id;
      if (!cp && !isHost) return json({ error: "not invited to this call" }, 403);
      if (cp?.state === "REMOVED" || cp?.state === "WAITING" || cp?.state === "DECLINED") {
        return json({ error: cp.state === "WAITING" ? "waiting for host to admit you" : "access denied" }, 403);
      }
      const role = isHost ? "HOST" : (cp?.role ?? "SPEAKER");
      const canPublish = role !== "LISTENER";
      const roomAdmin = role === "HOST" || role === "COHOST";
      const token = await signLiveKitJwt(me.id, me.name || "Bucks user", rm.room_name, { canPublish, roomAdmin });
      return json({ url: LIVEKIT_URL, token, room: rm.room_name, kind: rm.kind, role });
    }

    const cRes = await fetch(`${SUPABASE_URL}/rest/v1/calls?id=eq.${encodeURIComponent(call_id!)}&select=id,caller_id,callee_id,room_name,kind,status&limit=1`, { headers: restHeaders });
    const calls = (await cRes.json()) as Array<{ id: string; caller_id: string; callee_id: string; room_name: string; kind: string; status: string }>;
    const call = calls[0];
    if (!call || (call.caller_id !== me.id && call.callee_id !== me.id)) return json({ error: "call not found" }, 404);
    if (call.status !== "RINGING" && call.status !== "ANSWERED") return json({ error: "call has ended" }, 409);

    const token = await signLiveKitJwt(me.id, me.name || "Bucks user", call.room_name);
    return json({ url: LIVEKIT_URL, token, room: call.room_name, kind: call.kind, role: "SPEAKER" });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : "call-token error" }, 401);
  }
});
