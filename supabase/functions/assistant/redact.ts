// What never leaves Bucks for the model, and never comes back from it (docs/ai/SAFETY_AND_EVALS.md "Output scan").
// Plain TypeScript, no Deno APIs, so it can be tested anywhere: node --experimental-strip-types redact_test.ts

const DIGIT_ZERO_CODEPOINTS = [
  0x0660, // Arabic-Indic
  0x06f0, // Extended Arabic-Indic (Persian/Urdu)
  0x0966, // Devanagari
  0x09e6, // Bengali
  0x0a66, // Gurmukhi
  0x0ae6, // Gujarati
  0x0b66, // Odia
  0x0be6, // Tamil
  0x0c66, // Telugu
  0x0ce6, // Kannada
  0x0d66, // Malayalam
  0xff10, // Fullwidth
];

const NON_ASCII_DIGIT_RE = /[\u0660-\u0669\u06F0-\u06F9\u0966-\u096F\u09E6-\u09EF\u0A66-\u0A6F\u0AE6-\u0AEF\u0B66-\u0B6F\u0BE6-\u0BEF\u0C66-\u0C6F\u0CE6-\u0CEF\u0D66-\u0D6F\uFF10-\uFF19]/g;
const CONTROL_CHARS_RE = /[\x00-\x1F\x7F]+/g;

/** Converts Indic, Arabic-Indic, and fullwidth decimal digits to ASCII 0-9. */
export function normalizeDigits(text: string): string {
  return text.replace(NON_ASCII_DIGIT_RE, (ch) => {
    const code = ch.charCodeAt(0);
    for (const zero of DIGIT_ZERO_CODEPOINTS) {
      if (code >= zero && code <= zero + 9) return String(code - zero);
    }
    return ch;
  });
}

/** Strips ASCII control characters from untrusted data strings passed into prompts or UI cards. */
export function stripControlChars(text: string): string {
  return text.replace(CONTROL_CHARS_RE, " ").replace(/[ \t]{2,}/g, " ").trim();
}

const RULES: Array<[RegExp, string]> = [
  // Payment, phone, SMS, and web URI schemes before UPI-id/phone/domain rules so the whole URI is wiped.
  [/\bupi:\/\/[^\s"'<>]+/gi, "[UPI link removed]"],
  [/\btel:(?:\/\/)?\s*[+]?\d(?:[\d()\-.\s]{0,18}\d)?(?:;[^\s"'<>]*)?/gi, "[phone removed]"],
  [/\btel:(?:\/\/)?[^\s"'<>]+/gi, "[phone removed]"],
  [/\bsms:(?:\/\/)?\s*[+]?\d(?:[\d()\-.\s]{0,18}\d)?(?:\?[^\s"'<>]*)?/gi, "[link removed]"],
  [/\bsms:(?:\/\/)?[^\s"'<>]+/gi, "[link removed]"],
  [/\b(?:https?:\/\/|www\.)[^\s"'<>]+/gi, "[link removed]"],
  // UPI ids and e-mail addresses (name@bank, name@domain.tld).
  [/[A-Za-z0-9._%+-]{2,256}@[A-Za-z][A-Za-z0-9.-]{1,63}/g, "[UPI id removed]"],
  // Bare shorteners, chat/payment redirects, and suspicious or phishing domains.
  [/\b(?:bit\.ly|tinyurl\.com|t\.co|goo\.gl|rb\.gy|cutt\.ly|is\.gd|ow\.ly|shorturl\.at|tiny\.cc|t\.me|wa\.me|chat\.whatsapp\.com|api\.whatsapp\.com|forms\.gle|paytm\.me|upi\.link|ngrok(?:-free)?\.(?:io|app|dev))(?:\/[^\s"'<>]*|(?=$|[^A-Za-z0-9-]))/gi, "[link removed]"],
  [/(?<![.@\w])(?:[a-z0-9-]+\.)+(?:xyz|top|click|site|online|vip|buzz|icu|cfd|sbs|tk|ml|ga|cf|gq|pw|loan|win|monster|quest|cyou|rest|cam|link|cc|ws|su|biz|info|pro|club|fun)(?:\/[^\s"'<>]*|(?=$|[^A-Za-z0-9-]))/gi, "[link removed]"],
  [/(?<![.@\w])(?:[a-z0-9-]+\.)+(?:com|co\.in|net|org|example)(?:\/[^\s"'<>]*|(?=$|[^A-Za-z0-9-]))/gi, "[link removed]"],
  [/(?<![.@\w])(?:[a-z0-9-]{3,}\.)+(?:in|co|me|io|app|dev|ai|ly|gg|shop|store|live|pay|money|bank|finance)(?:\/[^\s"'<>]*|(?=$|[^A-Za-z0-9-]))/gi, "[link removed]"],
  [/(?<![.@\w])(?:[a-z0-9-]+\.)+(?:in|co|me|io|app|dev|ai|ly|gg|shop|store|live|pay|money|bank|finance)\/[^\s"'<>]*/gi, "[link removed]"],
  // A PIN, OTP or MPIN next to its number, either way round ("my pin is 4821", "4821 is the otp"), ASCII + Indic keywords.
  [/\b(?:upi\s*pin|m-?pin|pin|otp|passcode|password)\b[^\d\n]{0,16}\d{4,8}\b/gi, "[PIN removed]"],
  [/\b\d{4,8}\b[^\d\n]{0,12}\b(?:is\s+)?(?:my\s+|the\s+)?(?:upi\s*pin|m-?pin|pin|otp)\b/gi, "[PIN removed]"],
  [/(?:ओटीपी|पासवर्ड|ಓಟಿಪಿ|ஓடிபி|ఓటిపి|ഒടിപി|(?:पिन|ಪಿನ್|పిన్)(?!\s*(?:कोड|ಕೋಡ್|కోడ్|code)))[^\d\n]{0,16}\d{4,8}\b/g, "[PIN removed]"],
  [/\b\d{4,8}\b[^\d\n]{0,12}(?:ओटीपी|पासवर्ड|ಓಟಿಪಿ|ஓடிபி|ఓటిపి|ഒടിപി|(?:पिन|ಪಿನ್|పిన్)(?!\s*(?:कोड|ಕೋಡ್|కోడ్|code)))/g, "[PIN removed]"],
  // Indian tax/bank identifiers: PAN (ABCDE1234F) and IFSC (SBIN0001234).
  [/\b[A-Za-z]{5}\d{4}[A-Za-z]\b/g, "[PAN removed]"],
  [/\b[A-Za-z]{4}0[A-Za-z0-9]{6}\b/g, "[IFSC removed]"],
  // Contextual bank account numbers (9 to 18 digits, spaces or dashes allowed).
  [/\b(?:a\/c|acct|account|acc|bank)(?:\s*(?:no\.?|number|#))?[^\d\n]{0,12}\d(?:[ -]?\d){8,17}\b/gi, "[account removed]"],
  // +91 / 91-prefixed Indian mobile numbers before the 12-19 digit card rule (never truncates 16-digit RuPay cards starting with 6).
  [/(?:\+91[\s.-]?|\b91[\s.-]?)[6-9](?:\d{9}|\d{4}[\s.-]\d{5}|\d{2}[\s.-]\d{3}[\s.-]\d{4}|\d{3}[\s.-]\d{3}[\s.-]\d{3}|\d{2}[\s.-]\d{4}[\s.-]\d{3}|(?:[\s.-]\d){9})\b(?![\s.-]?\d)/g, "[phone removed]"],
  // Card and Aadhaar-like numbers: 12 to 19 digits, spaces or dashes allowed.
  [/\b\d(?:[ -]?\d){11,18}\b/g, "[number removed]"],
  // Indian mobile numbers with optional leading 0, spaced in standard groupings or single-digit evasion.
  [/\b0?[6-9](?:\d{9}|\d{4}[\s.-]\d{5}|\d{2}[\s.-]\d{3}[\s.-]\d{4}|\d{3}[\s.-]\d{3}[\s.-]\d{3}|\d{2}[\s.-]\d{4}[\s.-]\d{3}|(?:[\s.-]\d){9})\b/g, "[phone removed]"],
  // Bare bank-account-like numbers: 9 to 11 contiguous digits (short ₹ prices, pincodes, and 8-char order refs stay intact).
  [/\b\d{9,11}\b/g, "[number removed]"],
];

/** The text with Indic/Arabic digits normalized and phone numbers, URIs, suspicious domains, UPI ids, e-mails, PAN/IFSC, PINs, OTPs, bank accounts and card-like numbers replaced. */
export function redact(text: string): string {
  let t = normalizeDigits(text);
  for (const [re, by] of RULES) t = t.replace(re, by);
  return t;
}

/** For answers: also no links (the app opens Bucks pages itself; a link in a reply could only lead elsewhere). */
export function scrubReply(text: string): string {
  const noWeb = text.replace(/\bhttps?:\/\/\S+/gi, "").replace(/\bwww\.\S+/gi, "");
  return redact(noWeb).replace(/[ \t]{2,}/g, " ").trim();
}
