// node --experimental-strip-types supabase/functions/voice-live/session_test.ts   (or: deno run supabase/functions/voice-live/session_test.ts)
// The session with fake speech services and a fake gateway: sentences go to text-to-speech as they complete, the phone routes what was
// heard, barge-in cancels the gateway and the speech, a screened answer is replaced, the holding line, status lines, and the cost.
import { costPaise, type GatewayEvent, type Json, Sentencer, Session } from "./session.ts";

let failed = 0;
const check = (label: string, cond: boolean, detail?: unknown) => {
  if (cond) console.log(`ok ${label}`);
  else { failed++; console.log(`FAIL ${label}${detail === undefined ? "" : ` -> ${JSON.stringify(detail)}`}`); }
};
const tick = (ms = 0) => new Promise((r) => setTimeout(r, ms));

// ---------- Sentencer ----------
{
  const s = new Sentencer();
  check("no sentence yet", s.push("Two shops are").length === 0);
  check("first sentence once complete", JSON.stringify(s.push("Two shops are open. Ravi")) === JSON.stringify(["Two shops are open."]));
  check("not repeated", JSON.stringify(s.push("Two shops are open. Ravi Stores is")) === "[]");
  check("danda ends a sentence", JSON.stringify(s.push("Two shops are open. Ravi Stores is 1 km away। Want")) === JSON.stringify(["Ravi Stores is 1 km away।"]));
  check("finish says the rest", JSON.stringify(s.finish("Two shops are open. Ravi Stores is 1 km away। Want it?")) === JSON.stringify({ rest: "Want it?" }));
  const t = new Sentencer();
  t.push("Price is Rs. 40. Next");
  check("a trailing full stop waits for more text", JSON.stringify(new Sentencer().push("It costs 2.")) === "[]");
  check("replaced answer -> restart", "restart" in t.finish("I can't help with that on Bucks."));
}

// ---------- fakes ----------
type Log = { json: Json[]; spoken: string[]; cancels: number; flushes: number; aborted: number };
function rig(script: (body: Json, signal: AbortSignal) => AsyncIterable<GatewayEvent>) {
  const log: Log = { json: [], spoken: [], cancels: 0, flushes: 0, aborted: 0 };
  const asked: Json[] = [];
  const session = new Session(
    { json: (m) => log.json.push(m), audio: () => {} },
    { send: () => {}, close: () => {} },
    { speak: (t) => log.spoken.push(t), flush: () => log.flushes++, cancel: () => log.cancels++, close: () => {} },
    (body, signal) => { asked.push(body); signal.addEventListener("abort", () => log.aborted++); return script(body, signal); },
    "kn-IN",
    { sttPaisePerMin: 49, ttsPaisePerKchar: 200 },
  );
  return { session, log, asked };
}
async function* reply(parts: string[], done: Json, gapMs = 0): AsyncIterable<GatewayEvent> {
  yield { event: "meta", data: { route: "reason", model: "m" } };
  for (const p of parts) { if (gapMs) await tick(gapMs); yield { event: "delta", data: { text: p } }; }
  yield { event: "done", data: done };
}

// ---------- heard -> the phone routes; ask -> gateway -> speech ----------
{
  const { session, log, asked } = rig(() => reply(["ಎರಡು ಅಂಗಡಿಗಳು ತೆರೆದಿವೆ. ರವಿ"], { status: "ok", text: "ಎರಡು ಅಂಗಡಿಗಳು ತೆರೆದಿವೆ. ರವಿ ಸ್ಟೋರ್ಸ್ ಹತ್ತಿರ ಇದೆ.", cards: [{ id: "x" }] }));
  session.sttTranscript("  ಹತ್ತಿರ ಅಂಗಡಿ  ", "kn-IN");
  check("heard goes to the phone, not the gateway", log.json.at(-1)?.type === "heard" && log.json.at(-1)?.text === "ಹತ್ತಿರ ಅಂಗಡಿ" && asked.length === 0);
  await session.message({ type: "ask", text: "ಹತ್ತಿರ ಅಂಗಡಿ", context: { lat: 12.9, lng: 77.6, lang: "xx" } });
  check("gateway asked with voice + stream + session lang", asked[0]?.voice === true && asked[0]?.stream === true && (asked[0]?.context as Json).lang === "kn-IN");
  check("spoken by sentence", JSON.stringify(log.spoken) === JSON.stringify(["ಎರಡು ಅಂಗಡಿಗಳು ತೆರೆದಿವೆ.", "ರವಿ ಸ್ಟೋರ್ಸ್ ಹತ್ತಿರ ಇದೆ."]), log.spoken);
  check("reply forwarded with cards", log.json.some((m) => m.type === "reply" && Array.isArray(m.cards)));
  check("flushed once", log.flushes === 1);
  check("speaking until the phone has played it", session.state === "speaking");
  await session.message({ type: "playback_done" });
  check("then listening", session.state === "listening");
}

// ---------- barge-in while thinking ----------
{
  async function* slow(_b: Json, signal: AbortSignal): AsyncIterable<GatewayEvent> {
    yield { event: "meta", data: {} };
    await new Promise((r) => signal.addEventListener("abort", r));
  }
  const { session, log } = rig(slow);
  const p = session.message({ type: "ask", text: "biryani under 200" });
  await tick();
  check("thinking", session.state === "thinking");
  session.sttSpeechStart();
  await p;
  check("barge: gateway aborted, speech cancelled, phone told", log.aborted === 1 && log.cancels >= 1 && log.json.some((m) => m.type === "barge"));
  check("barge counted, back to listening", session.usage.bargeIns === 1 && session.state === "listening");
  check("nothing spoken after barge", log.spoken.length === 0);
}

// ---------- barge-in from the phone while speaking; speech start while listening is not a barge ----------
{
  const { session, log } = rig(() => reply([], { status: "ok", text: "Done." }));
  session.sttSpeechStart();
  check("speech while listening is not a barge", session.usage.bargeIns === 0 && !log.json.some((m) => m.type === "barge"));
  await session.message({ type: "ask", text: "my orders" });
  check("speaking", session.state === "speaking");
  await session.message({ type: "barge" });
  check("phone barge stops speech", session.usage.bargeIns === 1 && session.state === "listening");
}

// ---------- the screen replaces a streamed answer ----------
{
  const { session, log } = rig(() => reply(["Sure. Here is how to get"], { status: "blocked", text: "I can't help with that on Bucks." }));
  await session.message({ type: "ask", text: "x" });
  check("first sentence was spoken", log.spoken[0] === "Sure.");
  check("then dropped and the neutral line said", log.spoken.at(-1) === "I can't help with that on Bucks." && log.json.some((m) => m.type === "barge"));
}

// ---------- status without text -> a spoken status line in the session language (English fallback) ----------
{
  const { session, log } = rig(() => reply([], { status: "quota", remaining: 0 }));
  await session.message({ type: "lang", lang: "hi-IN" });
  await session.message({ type: "ask", text: "x" });
  check("quota line in Hindi", log.spoken[0]?.startsWith("आज के AI सवाल"), log.spoken);
}

// ---------- holding line when the first sentence is slow ----------
{
  const { session, log } = rig(() => reply(["Found three shops nearby."], { status: "ok", text: "Found three shops nearby. The closest is 400 m." }, 1000));
  await session.message({ type: "ask", text: "x" });
  check("holding line first, in Kannada", log.spoken[0] === "ಒಂದು ಕ್ಷಣ, ನೋಡುತ್ತಿದ್ದೇನೆ.", log.spoken);
  check("then the answer", log.spoken.slice(1).join(" ").endsWith("The closest is 400 m."), log.spoken);
}

// ---------- a locally answered line is just spoken; usage and cost ----------
{
  const { session, log, asked } = rig(() => reply([], { status: "ok", text: "x" }));
  session.audio(new Uint8Array(32_000 * 30));   // 30 s of audio
  await session.message({ type: "say", text: "Opening your orders." });
  check("say does not call the gateway", asked.length === 0 && log.spoken[0] === "Opening your orders.");
  const u = session.close();
  check("30 s of speech-to-text counted", Math.abs(u.sttS - 30) < 0.01);
  check("cost: 30 s at 49 p/min + 20 chars at 200 p/kchar = 29 paise", u.costPaise === 29 && costPaise(30, 20, { sttPaisePerMin: 49, ttsPaisePerKchar: 200 }) === 29, u);
  check("closed twice is the same", session.close().costPaise === 29);
  await session.message({ type: "say", text: "after close" });
  check("nothing after close", log.spoken.length === 1);
}

if (failed) throw new Error(`${failed} voice session case(s) failed`);
