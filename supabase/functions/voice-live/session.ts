// The live voice session, independent of transport and vendors (docs/VOICE_LIVE.md "Server"). index.ts wires it to a WebSocket and
// to Sarvam (sarvam.ts); a LiveKit worker can wire the same class to a room later. Plain TypeScript, no Deno APIs, so it runs in tests:
//   node --experimental-strip-types supabase/functions/voice-live/session_test.ts
//
// The phone stays the router. The server turns speech into text and text into speech; for each thing the person said it sends
// {type: "heard"} and the phone decides, exactly as for typed text: its rules and on-device model first (so "yes" confirms through the
// app's own confirmation sheet and biometrics), the cloud only when its gate says so. The phone then sends
//   {type: "ask", text, route, context}  -> this session calls the `assistant` gateway (voice: true, stream: true) and speaks the answer;
//   {type: "say", text}                  -> this session just speaks a line the phone already answered locally.
// Nothing here books, pays, sends or confirms: the gateway's reply (cards, a proposed action) is forwarded to the phone, which acts.
//
// Barge-in: speech starting while the session is thinking or speaking cancels the gateway call and the text-to-speech, and tells the
// phone to drop the audio it has buffered ({type: "barge"}). The phone also stops playback on its own the moment its local voice
// detector fires, and says so ({type: "barge"}), which is the faster of the two.

export type Json = Record<string, unknown>;

/** What the session sends the phone. */
export interface ClientOut {
  json(msg: Json): void;
  audio(chunk: Uint8Array): void;
}
/** Speech-to-text stream (one per session). Events come back through Session.stt* methods. */
export interface Stt { send(pcm16: Uint8Array): void; close(): void }
/** Text-to-speech stream. speak() queues text; flush() says no more text is coming for this answer; cancel() drops everything queued. */
export interface Tts { speak(text: string): void; flush(): void; cancel(): void; close(): void }
export type GatewayEvent = { event: "meta" | "delta" | "done"; data: Json };
/** One call to the assistant gateway as the person; must stop when the signal aborts. */
export type Gateway = (body: Json, signal: AbortSignal) => AsyncIterable<GatewayEvent>;

export type Prices = { sttPaisePerMin: number; ttsPaisePerKchar: number };
export type Usage = { openS: number; sttS: number; ttsChars: number; turns: number; bargeIns: number; costPaise: number };

// Said while a turn takes longer than HOLD_MS to produce its first sentence (docs/ai/VOICE_AND_VISION.md §1.3).
export const HOLDING: Record<string, string> = {
  en: "One moment, checking.",
  hi: "एक पल रुकिए, देख रहा हूँ।",
  kn: "ಒಂದು ಕ್ಷಣ, ನೋಡುತ್ತಿದ್ದೇನೆ.",
  ta: "ஒரு நிமிடம், பார்க்கிறேன்.",
  te: "ఒక్క క్షణం, చూస్తున్నాను.",
  ml: "ഒരു നിമിഷം, നോക്കുന്നു.",
};
// Said when the gateway answers without text (status other than ok). The phone shows its own screen for these too.
export const STATUS_LINES: Record<string, Record<string, string>> = {
  en: { quota: "That's all the AI questions for today. I can still open search for you.", consent: "Please agree to cloud AI on the screen first.",
        busy: "The assistant is busy right now. Please try again in a while.", off: "The assistant is off right now.",
        slow: "Too many questions in a short time. Try again in a few minutes.", blocked: "I can't help with that on Bucks.",
        unavailable: "I couldn't reach the assistant. Try again." },
  hi: { quota: "आज के AI सवाल पूरे हो गए। मैं सर्च खोल सकता हूँ।", consent: "पहले स्क्रीन पर क्लाउड AI के लिए हाँ कहिए।",
        busy: "अभी सहायक व्यस्त है। थोड़ी देर बाद कोशिश करें।", off: "सहायक अभी बंद है।",
        slow: "थोड़े समय में बहुत सवाल हो गए। कुछ मिनट बाद पूछिए।", blocked: "इसमें मैं Bucks पर मदद नहीं कर सकता।",
        unavailable: "सहायक तक नहीं पहुँच पाया। फिर कोशिश करें।" },
};
export const HOLD_MS = 900;

export function langKey(lang: string): string { return (lang || "en").slice(0, 2).toLowerCase(); }
export function holdingLine(lang: string): string { return HOLDING[langKey(lang)] ?? HOLDING.en; }
export function statusLine(lang: string, status: string): string {
  const k = langKey(lang);
  return STATUS_LINES[k]?.[status] ?? STATUS_LINES.en[status] ?? STATUS_LINES.en.unavailable;
}

export function costPaise(sttS: number, ttsChars: number, p: Prices): number {
  return Math.ceil((sttS / 60) * p.sttPaisePerMin + (ttsChars / 1000) * p.ttsPaisePerKchar);
}

/**
 * Cuts a streamed reply into sentences for text-to-speech. The gateway's deltas are "the reply so far" (each replaces the last), so
 * push() returns only the sentences completed since the last call. finish() takes the final text and returns what is left to say, or
 * {restart} when the final text no longer begins with what was already said (the content screen replaced it with the neutral line).
 */
export class Sentencer {
  private said = "";
  push(soFar: string): string[] {
    if (!soFar.startsWith(this.said)) return [];
    const rest = soFar.slice(this.said.length);
    const out: string[] = [];
    let start = 0;
    // A sentence ends at . ! ? । (Devanagari danda) or a newline, followed by a space or the end of what we have.
    const re = /[.!?।\n]+(?=\s|$)/g;
    let m: RegExpExecArray | null;
    while ((m = re.exec(rest))) {
      const end = m.index + m[0].length;
      if (end === rest.length && !/\n$/.test(m[0])) break;   // at the very end: the sentence may still grow ("Rs." / "2.5"), wait
      const s = rest.slice(start, end).trim();
      if (s) out.push(s);
      start = end;
    }
    this.said += rest.slice(0, start);
    return out;
  }
  finish(finalText: string): { rest: string } | { restart: string } {
    if (!finalText.startsWith(this.said)) return { restart: finalText.trim() };
    const rest = finalText.slice(this.said.length).trim();
    this.said = finalText;
    return { rest };
  }
}

type State = "listening" | "thinking" | "speaking" | "closed";

export class Session {
  state: State = "listening";
  readonly usage: Usage = { openS: 0, sttS: 0, ttsChars: 0, turns: 0, bargeIns: 0, costPaise: 0 };
  private turn: AbortController | null = null;
  private turnSeq = 0;
  private startedAt: number;
  private out: ClientOut;
  private stt: Stt;
  private tts: Tts;
  private gateway: Gateway;
  lang: string;
  private prices: Prices;
  private now: () => number;

  constructor(out: ClientOut, stt: Stt, tts: Tts, gateway: Gateway, lang: string, prices: Prices, now: () => number = Date.now) {
    this.out = out; this.stt = stt; this.tts = tts; this.gateway = gateway; this.lang = lang; this.prices = prices; this.now = now;
    this.startedAt = now();
  }

  // ---------- from the phone ----------
  /** 16-bit mono PCM at 16 kHz from the phone (echo-cancelled there). */
  audio(pcm16: Uint8Array) {
    if (this.state === "closed") return;
    this.usage.sttS += pcm16.byteLength / 32_000;
    this.stt.send(pcm16);
  }

  /** A control message from the phone. */
  async message(msg: Json) {
    if (this.state === "closed") return;
    switch (msg.type) {
      case "ask": {
        const text = typeof msg.text === "string" ? msg.text.trim().slice(0, 600) : "";
        if (!text) return;
        const context = msg.context && typeof msg.context === "object" ? { ...(msg.context as Json), lang: this.lang } : { lang: this.lang };
        await this.ask({ text, route: msg.route === "lite" ? "lite" : "reason", voice: true, stream: true, context });
        return;
      }
      case "say": {
        const text = typeof msg.text === "string" ? msg.text.trim().slice(0, 400) : "";
        if (!text) return;
        this.cancelTurn(false);
        this.state = "speaking";
        this.speak(text);
        this.tts.flush();
        return;
      }
      case "barge": this.barge(); return;
      case "playback_done": if (this.state === "speaking") this.state = "listening"; return;
      case "lang": if (typeof msg.lang === "string" && /^[a-z]{2}(-[A-Z]{2})?$/.test(msg.lang)) this.lang = msg.lang; return;
    }
  }

  // ---------- from speech-to-text ----------
  sttSpeechStart() {
    this.out.json({ type: "speech_start" });
    if (this.state === "thinking" || this.state === "speaking") this.barge();
  }
  /** A finished utterance. The phone routes it (see the top of this file). */
  sttTranscript(text: string, detectedLang?: string) {
    const t = text.trim();
    if (!t || this.state === "closed") return;
    this.out.json({ type: "heard", text: t, lang: detectedLang ?? this.lang });
  }

  // ---------- turns ----------
  private barge() {
    if (this.state !== "thinking" && this.state !== "speaking") return;
    this.usage.bargeIns++;
    this.cancelTurn(true);
    this.state = "listening";
  }

  private cancelTurn(tellPhone: boolean) {
    this.turn?.abort();
    this.turn = null;
    this.tts.cancel();
    if (tellPhone) this.out.json({ type: "barge" });
  }

  private speak(text: string) {
    this.usage.ttsChars += text.length;
    this.tts.speak(text);
  }

  private async ask(body: Json) {
    this.cancelTurn(this.state === "speaking" || this.state === "thinking");
    const ctl = new AbortController();
    this.turn = ctl;
    const seq = ++this.turnSeq;
    this.usage.turns++;
    this.state = "thinking";
    const sentences = new Sentencer();
    let spoke = false;
    const say = (s: string) => { if (!s || ctl.signal.aborted) return; spoke = true; this.state = "speaking"; this.speak(s); };
    const hold = setTimeout(() => { if (!spoke && !ctl.signal.aborted && this.turnSeq === seq) say(holdingLine(this.lang)); }, HOLD_MS);
    try {
      for await (const ev of this.gateway(body, ctl.signal)) {
        if (ctl.signal.aborted) return;
        if (ev.event === "meta") { this.out.json({ type: "meta", ...ev.data }); continue; }
        if (ev.event === "delta") {
          const soFar = typeof ev.data.text === "string" ? ev.data.text : "";
          this.out.json({ type: "delta", text: soFar });
          for (const s of sentences.push(soFar)) say(s);
          continue;
        }
        // done: the same JSON a plain gateway request returns. The phone renders cards and any proposed action from it.
        const done = ev.data;
        this.out.json({ type: "reply", ...done });
        const status = typeof done.status === "string" ? done.status : "unavailable";
        const text = typeof done.text === "string" ? done.text : "";
        if (status !== "ok" && !text) { say(statusLine(this.lang, status)); break; }
        const end = sentences.finish(text);
        if ("restart" in end) {
          // The screen replaced the answer: drop what is queued and say the final line instead.
          this.tts.cancel();
          this.out.json({ type: "barge" });
          say(end.restart);
        } else {
          say(end.rest);
        }
        break;
      }
    } catch (e) {
      if (ctl.signal.aborted) return;
      console.error("voice turn", e);
      say(statusLine(this.lang, "unavailable"));
    } finally {
      clearTimeout(hold);
      if (this.turn === ctl) {
        this.turn = null;
        if (!ctl.signal.aborted) {
          this.tts.flush();
          if (!spoke) this.state = "listening";
        }
      }
    }
  }

  /** Ends the session; returns what it used. Safe to call twice. */
  close(): Usage {
    if (this.state !== "closed") {
      this.cancelTurn(false);
      this.state = "closed";
      try { this.stt.close(); } catch { /* already closed */ }
      try { this.tts.close(); } catch { /* already closed */ }
      this.usage.openS = Math.round((this.now() - this.startedAt) / 1000);
      this.usage.costPaise = costPaise(this.usage.sttS, this.usage.ttsChars, this.prices);
    }
    return this.usage;
  }
}
