// What never leaves Bucks for the model, and never comes back from it (docs/ai/SAFETY_AND_EVALS.md "Output scan").
// Plain TypeScript, no Deno APIs, so it can be tested anywhere: node --experimental-strip-types redact_test.ts

const RULES: Array<[RegExp, string]> = [
  // A PIN, OTP or MPIN next to its number, either way round ("my pin is 4821", "4821 is the otp").
  [/\b(?:upi\s*pin|m-?pin|pin|otp|passcode|password)\b[^\d\n]{0,16}\d{4,8}\b/gi, "[PIN removed]"],
  [/\b\d{4,8}\b[^\d\n]{0,12}\b(?:is\s+)?(?:my\s+|the\s+)?(?:upi\s*pin|m-?pin|pin|otp)\b/gi, "[PIN removed]"],
  // Card and Aadhaar-like numbers: 12 to 19 digits, spaces or dashes allowed.
  [/\b\d(?:[ -]?\d){11,18}\b/g, "[number removed]"],
  // Indian mobile numbers with or without +91 / 0, spaced as people type them.
  [/(?:\+?91[\s-]?|\b0)?\b[6-9]\d{4}[\s-]?\d{5}\b/g, "[phone removed]"],
  // UPI ids and e-mail addresses (name@bank, name@domain.tld).
  [/[A-Za-z0-9._%+-]{2,256}@[A-Za-z][A-Za-z0-9.-]{1,63}/g, "[UPI id removed]"],
];

/** The text with phone numbers, UPI ids, e-mail addresses, PINs, OTPs and card-like numbers replaced. */
export function redact(text: string): string {
  let t = text;
  for (const [re, by] of RULES) t = t.replace(re, by);
  return t;
}

/** For answers: also no links (the app opens Bucks pages itself; a link in a reply could only lead elsewhere). */
export function scrubReply(text: string): string {
  return redact(text).replace(/\bhttps?:\/\/\S+/gi, "").replace(/\bwww\.\S+/gi, "").replace(/[ \t]{2,}/g, " ").trim();
}
