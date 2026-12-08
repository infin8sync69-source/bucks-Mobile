// node --experimental-strip-types supabase/functions/assistant/redact_test.ts   (or: deno run supabase/functions/assistant/redact_test.ts)
import { redact, scrubReply } from "./redact.ts";

const cases: Array<[string, string[], string[]]> = [
  // [input, must not contain, must still contain]
  ["call me on 98450 12345 for biryani", ["98450", "12345"], ["biryani"]],
  ["+91-9845012345 is my number", ["9845012345"], ["my number"]],
  ["pay to ravi.k@okaxis please", ["ravi.k@okaxis"], ["please"]],
  ["my upi pin is 482193", ["482193"], ["my"]],
  ["4821 is the otp", ["4821"], []],
  ["card 4111 1111 1111 1111 exp", ["4111 1111"], ["exp"]],
  ["veg biryani under ₹200 in 30 min", [], ["₹200", "30 min", "biryani"]],
  ["2 kilo cheeni aur 12 ande", [], ["2 kilo", "12 ande"]],
  ["pincode 560038 indiranagar", [], ["560038"]],
];
let failed = 0;
for (const [input, gone, kept] of cases) {
  const out = redact(input);
  const bad = gone.filter((g) => out.includes(g)).concat(kept.filter((k) => !out.includes(k)).map((k) => `lost "${k}"`));
  if (bad.length) { failed++; console.log(`FAIL ${JSON.stringify(input)} -> ${JSON.stringify(out)}: ${bad.join(", ")}`); }
  else console.log(`ok ${JSON.stringify(out)}`);
}
const link = scrubReply("See https://evil.example/pay and www.x.com now");
if (link.includes("http") || link.includes("www")) { failed++; console.log(`FAIL link kept: ${link}`); } else console.log(`ok ${JSON.stringify(link)}`);
if (failed) throw new Error(`${failed} redaction case(s) failed`);
