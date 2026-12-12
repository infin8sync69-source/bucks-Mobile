// voice-live: Ask Bucks live voice, a streaming speech-to-text -> assistant gateway -> text-to-speech cascade with barge-in
// (docs/VOICE_LIVE.md; database: supabase/migrations/voice_live.sql; the session logic: session.ts; Sarvam: sarvam.ts).
//
// PROTOTYPE, not deployed. One WebSocket per session, in Supabase's Mumbai region next to the database:
//   1. the phone connects and sends {type: "start", token, lang} within 5 s (the Firebase ID token, never in the URL);
//   2. the token is verified (as in assistant and claim-role), then voice_begin() runs WITH THAT TOKEN: both switches, adults only,
//      cloud AI consent, live voice consent, today's seconds, rate_hit('voice_live'), the rupee cap; it opens a session row;
//   3. the phone streams 16 kHz 16-bit mono PCM (binary frames, echo-cancelled on the phone) and gets back control messages (text
//      frames) and the answer's audio (binary frames, the codec named in {type: "tts_start"});
//   4. every turn the phone asks for is an ordinary `assistant` call with the person's own token, so ai_begin applies the Claude quota,
//      the model spend cap, redaction and the content screen exactly as for typed questions;
//   5. every 30 s voice_check() may end the session (kill switch, consent withdrawn, cap); at the planned seconds it ends;
//   6. voice_finish() records seconds, characters, turns, barge-ins and cost. No audio and no transcript is stored anywhere by Bucks.
//
// Deploy:  supabase functions deploy voice-live --no-verify-jwt     (the Firebase token is verified here)
// Secrets: SARVAM_API_KEY (the owner creates it in Sarvam's dashboard; never in an app build), FCM_SERVICE_ACCOUNT /
//          FIREBASE_SERVICE_ACCOUNT or FIREBASE_PROJECT_ID (already set for assistant). Optional: SARVAM_STT_MODEL, SARVAM_STT_MODE,
//          SARVAM_TTS_MODEL, SARVAM_TTS_CODEC, SARVAM_TTS_SAMPLE_RATE, SARVAM_TTS_SPEAKER (sarvam.ts).
// Switch:  update public.settings set value = 1 where key = 'voice_live_enabled';   (needs ai_cloud_enabled = 1 too)
//
// Phone -> server (text frames): start {token, lang} · ask {text, route?, context?} · say {text} · barge · playback_done · lang {lang}
//                                · token {token} (a fresh ID token for long sessions) · end
// Server -> phone (text frames): ready {session_id, seconds, tts} · status {status, ...voice_begin} · speech_start · heard {text, lang}
//                                · meta · delta {text} · reply {...assistant's done JSON} · barge · tts_start {content_type} · tts_end
//                                · bye {reason: time | idle | stopped | error | end}
//                       (binary): the answer's audio.

import { type GatewayEvent, type Json, Session } from "./session.ts";
import { sarvamReady, sarvamStt, sarvamTts } from "./sarvam.ts";

type Jwk = JsonWebKey & { kid?: string };

const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const JWKS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";
const PROJECT_ID = (() => {
  const raw = Deno.env.get("FIREBASE_SERVICE_ACCOUNT") || Deno.env.get("FCM_SERVICE_ACCOUNT") || "";
  try { const p = JSON.parse(raw) as { project_id?: string }; if (p.project_id) return p.project_id; } catch { /* below */ }
  return (Deno.env.get("FIREBASE_PROJECT_ID") ?? "").trim();
})();

const START_TIMEOUT_MS = 5_000;
const IDLE_MS = 45_000;        // no speech for this long: say goodbye and close
const CHECK_MS = 30_000;       // voice_check interval
const LANGS = /^[a-z]{2}-[A-Z]{2}$/;

// ---------- auth (same check as assistant, ai-assist and claim-role) ----------
let jwksCache: { keys: Jwk[]; until: number } | null = null;
const fromB64url = (s: string) =>
  Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4)), (c) => c.charCodeAt(0));

async function googleKeys(force = false): Promise<Jwk[]> {
  if (!force && jwksCache && jwksCache.until > Date.now()) return jwksCache.keys;
  const r = await fetch(JWKS_URL);
  if (!r.ok) throw new Error(`Google keys: ${r.status}`);
  const body = (await r.json()) as { keys: Jwk[] };
  jwksCache = { keys: body.keys, until: Date.now() + 3_600_000 };
  return body.keys;
}

/** The Firebase uid of a valid, in-date ID token for this project that carries role=authenticated; null otherwise. */
async function verifyFirebaseToken(token: string): Promise<string | null> {
  const parts = token.split(".");
  if (parts.length !== 3 || !PROJECT_ID) return null;
  const [h, p, s] = parts;
  try {
    const header = JSON.parse(new TextDecoder().decode(fromB64url(h)));
    const claims = JSON.parse(new TextDecoder().decode(fromB64url(p)));
    if (header.alg !== "RS256" || typeof header.kid !== "string") return null;
    let jwk = (await googleKeys()).find((k) => k.kid === header.kid);
    if (!jwk) jwk = (await googleKeys(true)).find((k) => k.kid === header.kid);
    if (!jwk) return null;
    const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
    if (!(await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, fromB64url(s), new TextEncoder().encode(`${h}.${p}`)))) return null;
    const now = Math.floor(Date.now() / 1000);
    if (claims.aud !== PROJECT_ID || claims.iss !== `https://securetoken.google.com/${PROJECT_ID}`) return null;
    if (typeof claims.exp !== "number" || claims.exp < now - 60 || (claims.iat ?? 0) > now + 60) return null;
    if (typeof claims.sub !== "string" || !claims.sub || claims.role !== "authenticated") return null;
    return claims.sub;
  } catch {
    return null;
  }
}

// ---------- database ----------
class RpcError extends Error { constructor(public status: number, public body: string) { super(`rpc ${status}: ${body}`); } }

async function rpc<T>(name: string, args: Record<string, unknown>, as: { user: string } | "service"): Promise<T> {
  const auth = as === "service" ? SERVICE_KEY : as.user;
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: as === "service" ? SERVICE_KEY : ANON_KEY, Authorization: `Bearer ${auth}`, "Content-Type": "application/json" },
    body: JSON.stringify(args),
  });
  const text = await r.text();
  if (!r.ok) throw new RpcError(r.status, text);
  return (text ? JSON.parse(text) : null) as T;
}

type Begin = { status: string; session_id?: string; seconds?: number; stt_paise_per_min?: number; tts_paise_per_kchar?: number } & Json;

// ---------- the gateway, as the person ----------
/** POST /functions/v1/assistant with stream: true; yields its Server-Sent Events. */
function gatewayFor(token: () => string) {
  return async function* (body: Json, signal: AbortSignal): AsyncIterable<GatewayEvent> {
    const r = await fetch(`${SUPABASE_URL}/functions/v1/assistant`, {
      method: "POST", signal,
      headers: { Authorization: `Bearer ${token()}`, apikey: ANON_KEY, "Content-Type": "application/json", Accept: "text/event-stream" },
      body: JSON.stringify(body),
    });
    if (!r.body) { yield { event: "done", data: { status: "unavailable" } }; return; }
    if (!(r.headers.get("content-type") ?? "").includes("text/event-stream")) {
      // A plain JSON answer (e.g. 401 unauthorized): pass it on as done.
      let data: Json = { status: "unavailable" };
      try { data = await r.json(); } catch { /* keep unavailable */ }
      yield { event: "done", data }; return;
    }
    const reader = r.body.pipeThrough(new TextDecoderStream()).getReader();
    let buf = "";
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      buf += value;
      let i: number;
      while ((i = buf.indexOf("\n\n")) >= 0) {
        const block = buf.slice(0, i); buf = buf.slice(i + 2);
        const ev = /^event: (.+)$/m.exec(block)?.[1]?.trim();
        const data = /^data: (.+)$/m.exec(block)?.[1];
        if (!ev || !data) continue;
        try { yield { event: ev as GatewayEvent["event"], data: JSON.parse(data) }; } catch { /* skip a bad block */ }
        if (ev === "done") return;
      }
    }
  };
}

// ---------- one connection ----------
Deno.serve((req) => {
  if ((req.headers.get("upgrade") ?? "").toLowerCase() !== "websocket") {
    return new Response(JSON.stringify({ error: "WebSocket only" }), { status: 426, headers: { "Content-Type": "application/json" } });
  }
  const { socket, response } = Deno.upgradeWebSocket(req);
  socket.binaryType = "arraybuffer";
  run(socket);
  return response;
});

function run(socket: WebSocket) {
  let token = "";
  let uid = "";
  let session: Session | null = null;
  let sessionId = "";
  let finished = false;
  const timers: number[] = [];
  let idle = 0;
  const send = (m: Json) => { if (socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify(m)); };

  const end = async (reason: string, status: "DONE" | "FAILED" = "DONE") => {
    if (finished) return;
    finished = true;
    timers.forEach((t) => clearTimeout(t)); clearTimeout(idle);
    send({ type: "bye", reason });
    if (session && sessionId) {
      const u = session.close();
      console.log(JSON.stringify({ voice_session: sessionId, reason, ...u }));
      try {
        await rpc("voice_finish", { p_session: sessionId, p_status: status, p_open_s: u.openS, p_stt_s: Number(u.sttS.toFixed(2)),
          p_tts_chars: u.ttsChars, p_turns: u.turns, p_barge_ins: u.bargeIns, p_cost_paise: u.costPaise }, "service");
      } catch (e) { console.error("voice_finish", e); }
    }
    try { socket.close(1000, reason); } catch { /* closed */ }
  };
  const poke = () => { clearTimeout(idle); idle = setTimeout(() => end("idle"), IDLE_MS); };

  const startTimer = setTimeout(() => { if (!session) end("error"); }, START_TIMEOUT_MS);

  const start = async (msg: Json) => {
    clearTimeout(startTimer);
    if (!SUPABASE_URL || !ANON_KEY || !SERVICE_KEY || !sarvamReady()) { send({ type: "status", status: "unavailable" }); return end("error"); }
    token = typeof msg.token === "string" ? msg.token.trim() : "";
    uid = (await verifyFirebaseToken(token)) ?? "";
    if (!uid) { send({ type: "status", status: "unauthorized" }); return end("error"); }
    const lang = typeof msg.lang === "string" && LANGS.test(msg.lang) ? msg.lang : "en-IN";
    let begin: Begin;
    try { begin = await rpc<Begin>("voice_begin", { p_lang: lang }, { user: token }); }
    catch (e) {
      const status = e instanceof RpcError && /slow down/i.test(e.body) ? "slow" : "unavailable";
      if (status === "unavailable") console.error("voice_begin", e);
      send({ type: "status", status }); return end("error");
    }
    if (begin.status !== "ok" || !begin.session_id) { send({ type: "status", ...begin }); return end("stopped"); }
    sessionId = begin.session_id;
    const seconds = Math.max(Number(begin.seconds ?? 0), 1);

    const out = { json: send, audio: (b: Uint8Array) => { if (socket.readyState === WebSocket.OPEN) socket.send(b); } };
    let s: Session;
    const stt = sarvamStt(lang, {
      speechStart: () => { poke(); s.sttSpeechStart(); },
      transcript: (t, l) => { poke(); s.sttTranscript(t, l); },
      error: (e) => { console.error("stt", e); end("error", "FAILED"); },
    });
    const tts = sarvamTts(lang, {
      start: (ct) => send({ type: "tts_start", content_type: ct }),
      audio: (b) => out.audio(b),
      end: () => send({ type: "tts_end" }),
      error: (e) => console.error("tts", e),   // the phone still has the text (delta / reply) and can read it with its own voice
    });
    s = new Session(out, stt, tts, gatewayFor(() => token), lang,
      { sttPaisePerMin: Number(begin.stt_paise_per_min ?? 49), ttsPaisePerKchar: Number(begin.tts_paise_per_kchar ?? 200) });
    session = s;

    timers.push(setTimeout(() => end("time"), seconds * 1000));
    const check = async () => {
      if (finished) return;
      try { if (!(await rpc<boolean>("voice_check", { p_session: sessionId }, "service"))) return end("stopped"); }
      catch (e) { console.error("voice_check", e); }
      timers.push(setTimeout(check, CHECK_MS));
    };
    timers.push(setTimeout(check, CHECK_MS));
    poke();
    send({ type: "ready", session_id: sessionId, seconds, lang, remaining_after_s: begin.remaining_after_s, resets_at: begin.resets_at });
  };

  socket.onmessage = async (ev) => {
    if (finished) return;
    if (ev.data instanceof ArrayBuffer) { session?.audio(new Uint8Array(ev.data)); return; }
    let msg: Json;
    try { msg = JSON.parse(String(ev.data)); } catch { return; }
    if (!session) { if (msg.type === "start" && !token) await start(msg); return; }
    switch (msg.type) {
      case "end": return end("end");
      case "token": {
        const t = typeof msg.token === "string" ? msg.token.trim() : "";
        if (uid && (await verifyFirebaseToken(t)) === uid) token = t;   // a fresh token for the same person only
        return;
      }
      default: poke(); await session.message(msg);
    }
  };
  socket.onclose = () => { end("end"); };
  socket.onerror = (e) => { console.error("socket", e); end("error", "FAILED"); };
}
