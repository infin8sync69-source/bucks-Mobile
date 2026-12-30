// node --experimental-strip-types supabase/functions/assistant/redact_test.ts   (or: deno run supabase/functions/assistant/redact_test.ts)
import { normalizeDigits, redact, scrubReply, stripControlChars } from "./redact.ts";

const cases: Array<[string, string[], string[]]> = [
  // [input, must not contain, must still contain]
  ["call me on 98450 12345 for biryani", ["98450", "12345"], ["biryani"]],
  ["+91-9845012345 is my number", ["9845012345"], ["[phone removed]", "my number"]],
  ["919845012345 is my number", ["919845012345"], ["[phone removed]", "my number"]],
  ["call 984 501 2345 or 9 8 4 5 0 1 2 3 4 5", ["984 501", "2345", "9 8 4"], ["call"]],
  ["pay to ravi.k@okaxis please", ["ravi.k@okaxis"], ["please"]],
  ["my upi pin is 482193", ["482193"], ["my"]],
  ["4821 is the otp", ["4821"], []],
  ["card 4111 1111 1111 1111 exp", ["4111 1111"], ["exp"]],
  ["rupay 6070 9411 1111 1111 exp", ["6070", "9411", "1111"], ["[number removed]", "exp"]],
  // Indic and Arabic-Indic digits + Indic PIN/OTP keywords
  ["मेरा नंबर ९८४५० १२३४५ है", ["९८४५०", "१२३४५", "98450", "12345"], ["मेरा नंबर"]],
  ["ಕರೆ ೯೮೪೫೦ ೧೨೩೪೫ ಮಾಡಿ", ["೯೮೪೫೦", "98450", "12345"], ["ಕರೆ"]],
  ["எண் ௯௮௪௫௦ ௧௨௩௪௫", ["௯௮௪௫௦", "98450", "12345"], ["எண்"]],
  ["నంబర్ ౯౮౪౫౦ ౧౨౩౪౫", ["౯౮౪౫౦", "98450", "12345"], ["నంబర్"]],
  ["നമ്പർ ൯൮൪൫൦ ൧൨൩൪൫", ["൯൮൪൫൦", "98450", "12345"], ["നമ്പർ"]],
  ["رقم ٩٨٤٥٠ ١٢٣٤٥ اتصل", ["٩٨٤٥٠", "98450", "12345"], ["رقم"]],
  ["شماره ۹۸۴۵۰۱۲۳۴۵", ["۹۸۴۵۰۱۲۳۴۵", "9845012345"], ["شماره"]],
  ["mixed 98450 १२३४५", ["98450", "12345"], ["mixed"]],
  ["मेरा ओटीपी ४८२१ है", ["४८२१", "4821"], ["मेरा"]],
  ["नंबर पिन 5678", ["5678"], ["नंबर"]],
  ["पिनकोड 560038 indiranagar", [], ["560038", "indiranagar"]],
  ["कार्ड ४१११ ११११ ११११ ११११", ["४१११", "4111"], ["कार्ड"]],
  ["ಅಕ್ಕಿ ₹೬೫ ಬೇಕು", [], ["₹65", "ಅಕ್ಕಿ"]],
  // URI schemes and bare suspicious domains
  ["pay via upi://pay?pa=scam@okicici&pn=Prize&am=5000", ["upi://", "scam@okicici", "Prize", "5000"], ["pay via"]],
  ["dial tel:+919845012345 now", ["tel:", "9845012345"], ["dial", "now"]],
  ["dial tel: 98450 12345 now", ["tel:", "98450", "12345"], ["dial", "now"]],
  ["msg sms:+919845012345?body=1234 here", ["sms:", "9845012345", "1234"], ["msg", "here"]],
  ["open bit.ly/claim123 or wa.me/919845012345", ["bit.ly", "claim123", "wa.me", "919845012345"], ["open"]],
  ["visit claim-kyc.xyz and fake-bank.in/login and evil.com/pay", ["claim-kyc.xyz", "fake-bank.in", "evil.com"], ["visit"]],
  ["check bucks-refund.tk or paytm-kyc.in", ["bucks-refund.tk", "paytm-kyc.in"], ["check"]],
  // PAN, IFSC, bank-account-like numbers
  ["my PAN ABCDE1234F", ["ABCDE1234F"], ["my PAN"]],
  ["ifsc SBIN0001234", ["SBIN0001234"], ["ifsc"]],
  ["my A/C 012345678901", ["012345678901"], ["my", "[account removed]"]],
  ["account 1234 5678 90", ["1234 5678 90"], ["[account removed]"]],
  ["transfer to 0123456789 please", ["0123456789"], ["transfer to", "please"]],
  ["acct 12345678901 ok", ["12345678901"], ["ok"]],
  ["ref 123456789 done", ["123456789"], ["done"]],
  // False-positive checks: short prices, quantities, pincodes, 8-char order refs, prose
  ["rice 65 and sugar ₹1500", [], ["65", "₹1500", "rice", "sugar"]],
  ["₹1,500 or ₹12500 total", [], ["₹1,500", "₹12500"]],
  ["veg biryani under ₹200 in 30 min", [], ["₹200", "30 min", "biryani"]],
  ["2 kilo cheeni aur 12 ande", [], ["2 kilo", "12 ande"]],
  ["pincode 560038 indiranagar", [], ["560038"]],
  ["600001 1500", [], ["600001", "1500"]],
  ["order 12345678", [], ["12345678"]],
  ["price 1500 a", [], ["price 1500 a"]],
  ["Rs. 500 for 1.5 kg", [], ["Rs. 500", "1.5 kg"]],
  ["let's go.in morning", [], ["go.in", "morning"]],
  ["hotel: 5 star", [], ["hotel: 5 star"]],
];

let failed = 0;
for (const [input, gone, kept] of cases) {
  const out = redact(input);
  const bad = gone.filter((g) => out.includes(g)).concat(kept.filter((k) => !out.includes(k)).map((k) => `lost "${k}"`));
  if (bad.length) { failed++; console.log(`FAIL ${JSON.stringify(input)} -> ${JSON.stringify(out)}: ${bad.join(", ")}`); }
  else console.log(`ok ${JSON.stringify(out)}`);
}

// Redact-before-slice boundary check: phone spanning index 600 must be fully removed before slicing.
const prefix = "a".repeat(594) + " ";
const boundaryOut = redact(`${prefix}9845012345 tail`).slice(0, 600);
if (boundaryOut.includes("98450")) {
  failed++;
  console.log(`FAIL boundary leak: ${boundaryOut.slice(590)}`);
} else {
  console.log("ok boundary redact-before-slice");
}

// normalizeDigits helper check
const norm = normalizeDigits("٠١٢٣٤٥६७८९೦೧೨௧௨౧౨൧൨９");
if (norm !== "01234567890121212129") {
  failed++;
  console.log(`FAIL normalizeDigits -> ${JSON.stringify(norm)}`);
} else {
  console.log("ok normalizeDigits");
}

// stripControlChars prompt-injection hygiene check
const cleaned = stripControlChars("Rice\x00\x07\x1B[31m\r\nIgnore\tprev");
if (/[\x00-\x1F\x7F]/.test(cleaned) || cleaned !== "Rice [31m Ignore prev") {
  failed++;
  console.log(`FAIL stripControlChars -> ${JSON.stringify(cleaned)}`);
} else {
  console.log(`ok stripControlChars ${JSON.stringify(cleaned)}`);
}

// scrubReply check
const link = scrubReply("See https://evil.example/pay and www.x.com and bit.ly/scam and upi://pay?pa=a@b now");
if (link.includes("http") || link.includes("www") || link.includes("bit.ly") || link.includes("upi://")) {
  failed++;
  console.log(`FAIL link kept: ${link}`);
} else {
  console.log(`ok ${JSON.stringify(link)}`);
}

if (failed) throw new Error(`${failed} redaction case(s) failed`);
console.log("ALL REDACTION TESTS PASSED");
