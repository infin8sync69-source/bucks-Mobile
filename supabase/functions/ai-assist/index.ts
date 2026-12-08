// Bucks "ai-assist": server-side proxy for Gemini (`gemini-flash-latest`) so no Google API key ever ships inside Android or iOS builds.
//
// Deploy:  supabase functions deploy ai-assist --no-verify-jwt   (verifies caller's Firebase RS256 ID token against Google JWKS)
// Secrets: GEMINI_API_KEY; optional FCM_SERVICE_ACCOUNT / FIREBASE_PROJECT_ID (defaults to Firebase project gen-lang-client-0213345088)
//
// Accepts POST { text: string, context?: string, schema?: string, places?: string[] } with a signed-in Firebase ID token.
// Enforces input caps and per-user rate limits, then maps the user's command into one validated tool JSON payload.

type Jwk = JsonWebKey & { kid?: string };

const GEMINI_API_KEY = (Deno.env.get("GEMINI_API_KEY") ?? "").trim();
const GEMINI_MODEL = (Deno.env.get("GEMINI_MODEL") ?? "gemini-flash-latest").trim();
const JWKS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";
const PROJECT_ID = (() => {
  const rawSa = Deno.env.get("FIREBASE_SERVICE_ACCOUNT") || Deno.env.get("FCM_SERVICE_ACCOUNT") || "";
  if (rawSa) {
    try {
      const parsed = JSON.parse(rawSa) as { project_id?: string };
      if (parsed.project_id) return parsed.project_id;
    } catch { /* fallback below */ }
  }
  return (Deno.env.get("FIREBASE_PROJECT_ID") || "gen-lang-client-0213345088").trim();
})();

const MAX_TEXT = 500;
const MAX_CONTEXT = 300;
const WINDOW_MS = 60_000;
const MAX_PER_WINDOW = 25;

const ALLOWED_TOOLS = new Set([
  "request_ride",
  "search_marketplace",
  "compare",
  "sort_results",
  "show_activity",
  "post_request",
  "go_online",
  "become_provider",
  "confirm_pending",
  "show_map",
  "cancel_pending",
  "help",
]);

const DEFAULT_SCHEMA = JSON.stringify({
  tools: [
    { name: "request_ride", description: "Book a ride", args: { vehicle: "BIKE|AUTO|CAB", destination: "place name or empty" } },
    { name: "search_marketplace", description: "Find providers, shops, food or skilled people", args: { query: "free text, e.g. sugar, plumber, biriyani" } },
    { name: "compare", description: "Compare providers for something", args: { query: "free text" } },
    { name: "sort_results", description: "Change result ordering", args: { by: "TRUST|NEAR|PRICE" } },
    { name: "show_activity", description: "Show my rides, orders and requests", args: {} },
    { name: "post_request", description: "Ask the community for something not listed", args: { what: "free text" } },
    { name: "go_online", description: "Driver goes online", args: {} },
    { name: "become_provider", description: "Start provider onboarding", args: {} },
    { name: "confirm_pending", description: "User confirms the pending action", args: {} },
    { name: "cancel_pending", description: "User cancels the pending action", args: {} },
    { name: "show_map", description: "Open the ride map", args: {} },
    { name: "help", description: "General question or anything else; include a short friendly reply in args.reply (<=160 chars)", args: { reply: "short helpful guidance" } },
  ],
});

const buckets = new Map<string, number[]>();
let jwksCache: { keys: Jwk[]; until: number } | null = null;

function allowRequest(userId: string): boolean {
  const now = Date.now();
  const recent = (buckets.get(userId) ?? []).filter((t) => now - t < WINDOW_MS);
  if (recent.length >= MAX_PER_WINDOW) {
    buckets.set(userId, recent);
    return false;
  }
  recent.push(now);
  buckets.set(userId, recent);
  if (buckets.size > 1000) {
    for (const [k, v] of buckets) {
      if (v.length === 0 || now - v[v.length - 1] >= WINDOW_MS) buckets.delete(k);
    }
  }
  return true;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

const fromB64url = (s: string) =>
  Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4)), (c) => c.charCodeAt(0));

async function googleKeys(): Promise<Jwk[]> {
  if (jwksCache && jwksCache.until > Date.now()) return jwksCache.keys;
  const r = await fetch(JWKS_URL);
  if (!r.ok) throw new Error(`Google keys: ${r.status}`);
  const body = (await r.json()) as { keys: Jwk[] };
  jwksCache = { keys: body.keys, until: Date.now() + 3_600_000 };
  return body.keys;
}

async function verifyFirebaseUser(authHeader: string | null): Promise<string | null> {
  if (!authHeader || !authHeader.startsWith("Bearer ")) return null;
  const token = authHeader.slice(7).trim();
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  const [h, p, s] = parts;
  try {
    const header = JSON.parse(new TextDecoder().decode(fromB64url(h)));
    const claims = JSON.parse(new TextDecoder().decode(fromB64url(p)));
    if (header.alg !== "RS256" || typeof header.kid !== "string") return null;
    let jwk = (await googleKeys()).find((k) => k.kid === header.kid);
    if (!jwk) {
      jwksCache = null;
      jwk = (await googleKeys()).find((k) => k.kid === header.kid);
    }
    if (!jwk) return null;
    const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
    const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, fromB64url(s), new TextEncoder().encode(`${h}.${p}`));
    if (!ok) return null;
    const now = Math.floor(Date.now() / 1000);
    if (claims.aud !== PROJECT_ID || claims.iss !== `https://securetoken.google.com/${PROJECT_ID}`) return null;
    if (typeof claims.exp !== "number" || claims.exp < now - 60 || (claims.iat ?? 0) > now + 60) return null;
    const sub = typeof claims.sub === "string" ? claims.sub : "";
    const role = typeof claims.role === "string" ? claims.role : "";
    if (!sub || role !== "authenticated") return null;
    return sub;
  } catch {
    return null;
  }
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  if (!GEMINI_API_KEY) return json({ error: "GEMINI_API_KEY secret is not configured" }, 503);

  const uid = await verifyFirebaseUser(req.headers.get("Authorization"));
  if (!uid) return json({ error: "unauthorized" }, 401);
  if (!allowRequest(uid)) return json({ error: "rate_limited" }, 429);

  let payload: { text?: unknown; context?: unknown; schema?: unknown; places?: unknown };
  try {
    payload = await req.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const text = typeof payload.text === "string" ? payload.text.trim().slice(0, MAX_TEXT) : "";
  if (!text) return json({ error: "text_required" }, 400);
  const context = typeof payload.context === "string" ? payload.context.trim().slice(0, MAX_CONTEXT) : "";
  const schema = typeof payload.schema === "string" && payload.schema.length <= 4000 ? payload.schema : DEFAULT_SCHEMA;
  const places = Array.isArray(payload.places)
    ? payload.places.filter((p): p is string => typeof p === "string").slice(0, 30).join(", ")
    : "";

  const prompt = [
    "You convert a user command for the Bucks local super app into one JSON tool call.",
    `Tools:\n${schema}`,
    context ? `Context: ${context}` : "",
    places ? `Known places: ${places}` : "",
    `Reply with JSON only: {"tool":..., "args":{...}, "confidence":0-1}. If tool is "help", include a concise helpful answer (max 160 chars) in args.reply. Command: ${JSON.stringify(text)}`,
  ].filter(Boolean).join("\n");

  const upstream = await fetch(
    `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(GEMINI_MODEL)}:generateContent`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-goog-api-key": GEMINI_API_KEY,
      },
      body: JSON.stringify({
        contents: [{ parts: [{ text: prompt }] }],
        generationConfig: { responseMimeType: "application/json", temperature: 0 },
      }),
    },
  );

  if (!upstream.ok) {
    console.error("Gemini error:", upstream.status, await upstream.text().catch(() => ""));
    return json({ error: "upstream_unavailable" }, 502);
  }

  const body = await upstream.json().catch(() => null);
  const rawText = String(body?.candidates?.[0]?.content?.parts?.[0]?.text ?? "")
    .trim()
    .replace(/^```json\s*/i, "")
    .replace(/^```/, "")
    .replace(/```$/, "")
    .trim();

  let parsed: Record<string, unknown>;
  try {
    parsed = JSON.parse(rawText);
  } catch {
    return json({ error: "malformed_model_reply" }, 502);
  }

  const tool = typeof parsed.tool === "string" && ALLOWED_TOOLS.has(parsed.tool) ? parsed.tool : "help";
  const rawArgs = parsed.args && typeof parsed.args === "object" ? (parsed.args as Record<string, unknown>) : {};
  const args: Record<string, string> = {};
  for (const [k, v] of Object.entries(rawArgs)) {
    args[k] = v == null ? "" : String(v).slice(0, 200);
  }
  const confRaw = Number(parsed.confidence ?? 0.8);
  const confidence = Number.isFinite(confRaw) ? Math.min(Math.max(confRaw, 0), 1) : 0.8;

  return json({ tool, args, confidence, model: GEMINI_MODEL });
});
