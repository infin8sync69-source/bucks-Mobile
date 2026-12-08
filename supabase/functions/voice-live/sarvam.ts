// Sarvam streaming speech-to-text (Saaras) and text-to-speech (Bulbul) over WebSocket, for the voice session (session.ts).
// The key (SARVAM_API_KEY) lives only in this function's secrets; the phones never see it.
//
// PROTOTYPE: the wire format below follows Sarvam's streaming docs as read on 2026-12-08 (docs.sarvam.ai: "Streaming Speech-to-Text
// API", "Streaming Text-to-Speech API"). It has not yet been run against Sarvam. Before the first deploy, check against the docs:
//   - the query parameters and the audio message shape for /speech-to-text/ws, and the names of the VAD events;
//   - the config message, codec names and the "final" event for /text-to-speech/ws;
//   - that the Supabase Edge Runtime passes `headers` on an outgoing WebSocket (Deno does; the subscription key goes in a header).
// Everything vendor-specific is in this file, so swapping in Google Chirp 3 or a self-hosted model touches nothing else.

import type { Stt, Tts } from "./session.ts";

const KEY = (Deno.env.get("SARVAM_API_KEY") ?? "").trim();
const STT_MODEL = Deno.env.get("SARVAM_STT_MODEL") ?? "saaras:v3";
const STT_MODE = Deno.env.get("SARVAM_STT_MODE") ?? "codemix";     // Hinglish and other mixed speech, in the script people expect
const TTS_MODEL = Deno.env.get("SARVAM_TTS_MODEL") ?? "bulbul:v3";
const TTS_CODEC = Deno.env.get("SARVAM_TTS_CODEC") ?? "linear16";  // raw PCM: the phones play it with AudioTrack / AVAudioPlayerNode
const TTS_RATE = Number(Deno.env.get("SARVAM_TTS_SAMPLE_RATE") ?? "22050");
const TTS_SPEAKER = Deno.env.get("SARVAM_TTS_SPEAKER") ?? "";      // empty: Sarvam's default voice for the language

// Languages each side covers (Sarvam's lists, 2026-12). A language outside TTS_LANGS gets its answer on screen only.
export const STT_LANGS = new Set(["hi-IN", "kn-IN", "ta-IN", "te-IN", "ml-IN", "bn-IN", "mr-IN", "gu-IN", "pa-IN", "od-IN", "en-IN"]);
export const TTS_LANGS = new Set(["hi-IN", "kn-IN", "ta-IN", "te-IN", "ml-IN", "bn-IN", "mr-IN", "gu-IN", "pa-IN", "od-IN", "en-IN"]);

export const sarvamReady = () => KEY.length > 0;

type Ws = WebSocket;
function open(url: string): Ws {
  // Deno's WebSocket takes a non-standard second argument with headers.
  // deno-lint-ignore no-explicit-any
  return new (WebSocket as any)(url, { headers: { "api-subscription-key": KEY } }) as Ws;
}

function b64(bytes: Uint8Array): string {
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
}
function unb64(s: string): Uint8Array { return Uint8Array.from(atob(s), (c) => c.charCodeAt(0)); }

export type SttHandlers = {
  speechStart(): void;
  transcript(text: string, lang?: string): void;
  error(e: unknown): void;
};

/** Streaming speech-to-text. Audio is batched to ~100 ms per message (3,200 bytes of 16 kHz 16-bit mono). */
export function sarvamStt(lang: string, h: SttHandlers): Stt {
  const q = new URLSearchParams({
    "language-code": STT_LANGS.has(lang) ? lang : "unknown",   // unknown = detect
    model: STT_MODEL, mode: STT_MODE, sample_rate: "16000", input_audio_codec: "pcm_s16le",
    vad_signals: "true", high_vad_sensitivity: "true",
  });
  const ws = open(`wss://api.sarvam.ai/speech-to-text/ws?${q}`);
  let buf: Uint8Array[] = [], size = 0, ready = false;
  const pending: string[] = [];
  const post = (m: string) => { if (ready) ws.send(m); else pending.push(m); };
  ws.onopen = () => { ready = true; for (const m of pending.splice(0)) ws.send(m); };
  ws.onerror = (e) => h.error(e);
  ws.onmessage = (ev) => {
    let m: { type?: string; data?: Record<string, unknown> };
    try { m = JSON.parse(String(ev.data)); } catch { return; }
    if (m.type === "events") {
      const sig = String(m.data?.signal_type ?? "");
      if (sig === "START_SPEECH") h.speechStart();
    } else if (m.type === "data") {
      const t = typeof m.data?.transcript === "string" ? m.data.transcript : "";
      const l = typeof m.data?.language_code === "string" ? m.data.language_code : undefined;
      if (t) h.transcript(t, l);
    } else if (m.type === "error") {
      h.error(new Error(`sarvam stt: ${JSON.stringify(m.data).slice(0, 200)}`));
    }
  };
  return {
    send(pcm) {
      buf.push(pcm); size += pcm.byteLength;
      if (size < 3_200) return;
      const all = new Uint8Array(size); let o = 0; for (const b of buf) { all.set(b, o); o += b.byteLength; }
      buf = []; size = 0;
      post(JSON.stringify({ audio: { data: b64(all), sample_rate: "16000", encoding: "audio/wav" } }));
    },
    close() { try { ws.close(); } catch { /* closed */ } },
  };
}

export type TtsHandlers = { audio(chunk: Uint8Array): void; start(contentType: string): void; end(): void; error(e: unknown): void };

/**
 * Streaming text-to-speech. cancel() closes the socket (dropping whatever Sarvam still has queued) and the next speak() opens a new
 * one, so audio from a cancelled answer can never reach the phone after a barge-in.
 */
export function sarvamTts(lang: string, h: TtsHandlers): Tts {
  let ws: Ws | null = null, ready = false, gen = 0;
  let pending: string[] = [];
  const connect = () => {
    const my = ++gen;
    ready = false; pending = [];
    const s = open(`wss://api.sarvam.ai/text-to-speech/ws?model=${encodeURIComponent(TTS_MODEL)}&send_completion_event=true`);
    s.onopen = () => {
      if (my !== gen) return;
      s.send(JSON.stringify({ type: "config", data: {
        target_language_code: TTS_LANGS.has(lang) ? lang : "en-IN", ...(TTS_SPEAKER ? { speaker: TTS_SPEAKER } : {}),
        output_audio_codec: TTS_CODEC, speech_sample_rate: TTS_RATE, min_buffer_size: 30, max_chunk_length: 150 } }));
      ready = true;
      for (const m of pending.splice(0)) s.send(m);
    };
    s.onerror = (e) => { if (my === gen) h.error(e); };
    let started = false;
    s.onmessage = (ev) => {
      if (my !== gen) return;   // a cancelled answer: drop
      let m: { type?: string; data?: Record<string, unknown> };
      try { m = JSON.parse(String(ev.data)); } catch { return; }
      if (m.type === "audio" && typeof m.data?.audio === "string") {
        if (!started) { started = true; h.start(String(m.data.content_type ?? `audio/l16;rate=${TTS_RATE}`)); }
        h.audio(unb64(m.data.audio));
      } else if (m.type === "event" && m.data?.event_type === "final") {
        started = false; h.end();
      } else if (m.type === "error") {
        h.error(new Error(`sarvam tts: ${JSON.stringify(m.data).slice(0, 200)}`));
      }
    };
    ws = s;
  };
  const post = (m: string) => { if (!ws) connect(); if (ready) ws!.send(m); else pending.push(m); };
  return {
    speak(text) { post(JSON.stringify({ type: "text", data: { text } })); },
    flush() { if (ws) post(JSON.stringify({ type: "flush" })); },
    cancel() { if (ws) { gen++; try { ws.close(); } catch { /* closed */ } ws = null; ready = false; pending = []; } },
    close() { this.cancel(); },
  };
}
