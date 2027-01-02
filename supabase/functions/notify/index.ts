// Bucks "notify": turns database events into push notifications through Firebase Cloud Messaging (HTTP v1).
//
// Called by the pg_net triggers in supabase/migrations/push.sql with {table, type, record, old_record}.
// Works out who should hear about the event, drops anyone who turned that kind of notification off, marks messages
// quiet during the person's quiet hours (Asia/Kolkata), skips muted chats, and sends one data-only message per phone.
// The app (data/Push.kt) draws the notification from the data keys: type, title, body, route, quiet.
//
// Deploy:  supabase functions deploy notify --no-verify-jwt        (the shared secret is the authentication)
// Secrets: FCM_SERVICE_ACCOUNT; the webhook secret comes from push_config (or BUCKS_WEBHOOK_SECRET) (see docs/PUSH_SETUP.md). SUPABASE_URL and
//          SUPABASE_SERVICE_ROLE_KEY are injected by Supabase.
// No dependencies: PostgREST over fetch, RS256 through WebCrypto.

type Row = Record<string, any>;
type Op = "INSERT" | "UPDATE" | "DELETE";
type Kind = "messages" | "orders" | "order_ring" | "tasks" | "ride" | "call" | "call_cancel" | "social";
// orders / tasks: my businesses' new orders and the trips I drive; my_orders / my_trips: orders I place and rides or
// deliveries I book. Same keys and labels as NOTIFY_KEYS in the app (ui/screens/SettingsScreens.kt).
type NotifyKey = "messages" | "sync_requests" | "moments" | "comments" | "orders" | "tasks" | "my_orders" | "my_trips" | "offers" | "safety";

interface DbEvent { table: string; type: Op; record: Row; old_record?: Row | null }
/** One notification for one person, before their settings are applied. */
interface Note {
  to: string; key: NotifyKey; type: Kind; title: string; body: string;
  /** Screen the tap opens (Push.safeRoute in the app). Empty: the tap only brings the app forward. */
  route: string;
  /** The exact thing to open (person/<id>, moments/<id>) for apps that know it; older apps use route. */
  open?: string;
  /** Time-critical (a rider at the door): delivered loud even during quiet hours. */
  urgent?: boolean;
  /** Same tag replaces the previous one on the phone (FCM collapse key). */
  tag?: string;
  /** Silent control push for Android data handlers only (never sent as an iOS APNs alert). */
  androidOnly?: boolean;
}
interface ServiceAccount { project_id: string; client_email: string; private_key: string; token_uri?: string }

const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
// The shared secret the database trigger sends. BUCKS_WEBHOOK_SECRET when set; otherwise read from push_config (the same row
// the trigger reads, so there is nothing to copy by hand). Re-read every 5 minutes so a rotated secret takes effect.
const ENV_SECRET = Deno.env.get("BUCKS_WEBHOOK_SECRET") ?? "";
let dbSecret: { value: string; until: number } | null = null;
const FCM_SERVICE_ACCOUNT = Deno.env.get("FCM_SERVICE_ACCOUNT") ?? "";
const MOMENT_FANOUT_CAP = 500;
const BATCH = 20;

// ---------- PostgREST as the service role (row-level security does not apply) ----------

const restHeaders = { apikey: SERVICE_KEY, Authorization: `Bearer ${SERVICE_KEY}` };

async function select<T = Row>(table: string, query: string): Promise<T[]> {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/${table}?${query}`, { headers: restHeaders });
  if (!r.ok) throw new Error(`select ${table}: ${r.status} ${await r.text()}`);
  return await r.json();
}
async function one<T = Row>(table: string, query: string): Promise<T | null> { return (await select<T>(table, `${query}&limit=1`))[0] ?? null; }
async function remove(table: string, query: string): Promise<void> {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/${table}?${query}`, { method: "DELETE", headers: { ...restHeaders, Prefer: "return=minimal" } });
  if (!r.ok) console.error(`delete ${table}: ${r.status} ${await r.text()}`);
}
const inList = (ids: string[]) => `in.(${ids.map((i) => `"${i}"`).join(",")})`;

async function names(ids: string[]): Promise<Map<string, string>> {
  const want = [...new Set(ids.filter(Boolean))];
  if (want.length === 0) return new Map();
  const rows = await select<{ id: string; name: string }>("profiles", `id=${inList(want)}&select=id,name`);
  return new Map(rows.map((p) => [p.id, p.name?.trim() || "Someone"]));
}
const nameOf = (m: Map<string, string>, id: string | null | undefined) => (id && m.get(id)) || "Someone";

// ---------- who hears about what ----------

async function plan(ev: DbEvent): Promise<Note[]> {
  const r = ev.record;
  switch (ev.table) {
    case "messages": return ev.type === "INSERT" ? await forMessage(r) : [];
    case "calls": return await forCall(r, ev.old_record ?? null);
    case "call_participants": return await forCallParticipant(r, ev.old_record ?? null);
    case "orders": return ev.type === "INSERT" ? await forNewOrder(r) : ev.type === "UPDATE" ? await forOrderStatus(r) : [];
    case "tasks": return ev.type === "UPDATE" ? await forTaskStatus(r, ev.old_record ?? null) : ev.type === "INSERT" ? await ringDrivers(r, []) : [];
    case "syncs": return ev.type === "INSERT" ? await forSyncRequest(r) : ev.type === "UPDATE" ? await forSyncAccepted(r, ev.old_record ?? null) : [];
    case "moments": return ev.type === "INSERT" ? await forMoment(r) : [];
    case "posts": return ev.type === "INSERT" ? await forListingPost(r) : [];
    case "post_comments": return ev.type === "INSERT" ? await forComment(r) : [];
    case "post_votes": return ev.type === "INSERT" || ev.type === "UPDATE" ? await forLike(r, ev.old_record ?? null) : [];
    case "moment_views": return ev.type === "INSERT" || ev.type === "UPDATE" ? await forReaction(r, ev.old_record ?? null) : [];
    case "sos_events": return ev.type === "INSERT" ? await forSos(r) : [];
    case "ride_alerts": return ev.type === "INSERT" ? forRideAlert(r) : [];
    case "notifications": return ev.type === "INSERT" ? forNotification(r) : [];
    default: return [];
  }
}

// ---------- safety (trip_safety.sql) ----------

/** Every staff member hears about an SOS at once, loud, whatever their settings. */
async function forSos(e: Row): Promise<Note[]> {
  const staff = await select<{ profile_id: string }>("staff", "select=profile_id");
  if (staff.length === 0) return [];
  const who = nameOf(await names([e.profile_id]), e.profile_id);
  const what = e.role === "RIDER" ? "a rider during a trip" : e.role === "DRIVER" ? "a driver during a trip" : e.role === "AUTO" ? "automatic: a rider didn't answer \"Are you OK?\"" : "no trip";
  return staff.filter((s) => s.profile_id !== e.profile_id).map((s) => ({
    to: s.profile_id, key: "safety", type: "tasks", urgent: true, tag: `sos-${e.id}`,
    title: `SOS: ${who}`, body: `${what}. Open the SOS queue and call them now.`, route: "home",
  }));
}

/** The rider of a ride that stopped, went off route or went silent: "Are you OK?". */
function forRideAlert(a: Row): Note[] {
  const why = a.kind === "STOPPED" ? "Your ride has stopped for a while." : a.kind === "OFF_ROUTE" ? "Your ride looks off its route." : "We lost your driver's location.";
  return [{ to: a.rider_id, key: "safety", type: "tasks", urgent: true, tag: `ride-check-${a.task_id}`,
    title: "Are you OK?", body: `${why} Open Bucks and tap I'm OK, or SOS.`, route: "" }];
}

function attachmentText(a: Row | null | undefined): string {
  if (!a) return "Sent a message";
  const mime = String(a.mime ?? "");
  if (mime.startsWith("image/")) return "Sent a photo";
  if (mime.startsWith("video/")) return "Sent a video";
  if (mime.startsWith("audio/")) return "Sent a voice note";
  return a.name ? `Sent a file: ${a.name}` : "Sent a file";
}

async function forCall(c: Row, old: Row | null): Promise<Note[]> {
  if (c.caller_id === c.callee_id || !c.callee_id) return [];
  const caller = nameOf(await names([c.caller_id]), c.caller_id);
  const kindLow = c.kind === "VIDEO" ? "video call" : "voice call";
  if (!old && c.status === "RINGING") {
    return [{
      to: c.callee_id, key: "messages", type: "call", urgent: true, tag: `call-${c.id}`,
      title: caller, body: `Incoming ${kindLow}`, route: `call/${c.id}`,
    }];
  }
  if (old?.status === "RINGING" && c.status === "MISSED") {
    return [
      {
        to: c.callee_id, key: "messages", type: "call_cancel", urgent: true, androidOnly: true, tag: `call-cancel-${c.id}`,
        title: "", body: "", route: `call/${c.id}`,
      },
      {
        to: c.callee_id, key: "messages", type: "messages", tag: `call-${c.id}`,
        title: `Missed ${kindLow}`, body: `From ${caller}. Tap to call back.`, route: `chat/${c.conversation_id}`,
      },
    ];
  }
  if (old?.status === "RINGING" && ["ENDED", "DECLINED", "ANSWERED"].includes(String(c.status))) {
    return [{
      to: c.callee_id, key: "messages", type: "call_cancel", urgent: true, androidOnly: true, tag: `call-cancel-${c.id}`,
      title: "", body: "", route: `call/${c.id}`,
    }];
  }
  return [];
}

async function forCallParticipant(p: Row, old: Row | null): Promise<Note[]> {
  if (!p.profile_id || !p.room_id || p.profile_id === p.invited_by) return [];
  if (p.state === "INVITED" && (!old || old.state !== "INVITED")) {
    const rm = await one<{ title: string; kind: string; mode: string; status: string }>("call_rooms", `id=eq.${p.room_id}&select=title,kind,mode,status`);
    if (!rm || rm.status === "ENDED") return [];
    const who = nameOf(await names([p.invited_by]), p.invited_by);
    const kindLow = rm.kind === "VIDEO" ? "video call" : "voice call";
    return [{
      to: p.profile_id, key: "messages", type: "call", urgent: true, tag: `room-${p.room_id}`,
      title: rm.title || who, body: `${who} invited you to a ${kindLow}`, route: `room/${p.room_id}`,
    }];
  }
  if (old?.state === "INVITED" && ["LEFT", "DECLINED", "REMOVED", "JOINED"].includes(String(p.state))) {
    return [{
      to: p.profile_id, key: "messages", type: "call_cancel", urgent: true, androidOnly: true, tag: `room-cancel-${p.room_id}`,
      title: "", body: "", route: `room/${p.room_id}`,
    }];
  }
  return [];
}

async function forMessage(m: Row): Promise<Note[]> {
  if (m.deleted_at) return [];
  // Call cards written by end_call() are alerted via push_calls (forCall) instead of chat message pushes.
  if (m.attachment && String((m.attachment as Row).type ?? "") === "call") return [];
  const conv = await one("conversations", `id=eq.${m.conversation_id}&select=id,kind,title`);
  if (!conv) return [];
  const members = await select<{ profile_id: string; muted_until: string | null }>("conversation_members", `conversation_id=eq.${m.conversation_id}&select=profile_id,muted_until`);
  const others = members.filter((x) => x.profile_id !== m.sender_id);
  if (others.length === 0) return [];
  // People who blocked the sender never hear from them, even inside a group.
  const blocks = await select<{ blocker_id: string }>("blocks", `blocked_id=eq.${m.sender_id}&blocker_id=${inList(others.map((o) => o.profile_id))}&select=blocker_id`);
  const blocked = new Set(blocks.map((b) => b.blocker_id));
  const now = Date.now();
  const sender = nameOf(await names([m.sender_id]), m.sender_id);
  // An end-to-end encrypted message (chat_e2ee.sql): the server can't read it, and the envelope must never reach a lock screen.
  const encrypted = String(m.body ?? "").startsWith("mls1:");
  const body = encrypted ? "New encrypted message"
    : m.moment_id ? `Replied to your moment: ${m.body || ""}`.trim() : (String(m.body ?? "").trim() || attachmentText(m.attachment));
  const title = conv.kind === "DIRECT" ? sender : `${sender} · ${conv.title || (conv.kind === "GROUP" ? "Group" : "Chat")}`;
  return others
    .filter((x) => !blocked.has(x.profile_id) && !(x.muted_until && Date.parse(x.muted_until) > now))
    .map((x) => ({ to: x.profile_id, key: "messages", type: "messages", title, body, route: `chat/${m.conversation_id}`, tag: `chat-${m.conversation_id}` }));
}

function lineSummary(lines: unknown): { items: string; count: number } {
  const arr = Array.isArray(lines) ? (lines as Row[]) : [];
  const count = arr.reduce((s, l) => s + Number(l.qty ?? 1), 0);
  const shown = arr.slice(0, 3).map((l) => `${l.name ?? "Item"} × ${l.qty ?? 1}`).join(", ");
  return { items: arr.length > 3 ? `${shown} +${arr.length - 3} more` : shown, count };
}

async function forNewOrder(o: Row): Promise<Note[]> {
  const listing = await one("listings", `id=eq.${o.listing_id}&select=id,title`);
  const staff = await select<{ profile_id: string }>("listing_members", `listing_id=eq.${o.listing_id}&role=in.(OWNER,ADMIN)&select=profile_id`);
  if (staff.length === 0) return [];
  const buyer = nameOf(await names([o.buyer_id]), o.buyer_id);
  const { items } = lineSummary(o.lines);
  const mode = o.delivery_mode === "PICKUP" ? "customer will collect" : o.delivery_mode === "STORE_RIDER" ? "delivery by your rider" : "delivery by a Bucks rider";
  const pay = o.payment === "COD" ? ", cash on delivery" : "";
  return staff.map((s) => ({
    to: s.profile_id, key: "orders", type: "order_ring", urgent: true, tag: `order-ring-${o.id}`,
    title: `New order · ₹${o.subtotal} · ${listing?.title ?? "your shop"}`,
    body: `${buyer}: ${items || "order"} · ${mode}${pay}. Accept within 5 minutes.`,
    route: `orders-for/${o.listing_id}`,
  }));
}

async function forOrderStatus(o: Row): Promise<Note[]> {
  const listing = await one("listings", `id=eq.${o.listing_id}&select=id,title`);
  const shop = listing?.title ?? "The shop";
  const drop = o.drop_label ? ` to ${o.drop_label}` : "";
  const text: Record<string, [string, string]> = {
    FINDING_RIDER: [`${shop} is finding a rider`, `They'll start preparing your order once a delivery rider confirms.`],
    ACCEPTED: [`${shop} accepted your order`, o.delivery_mode === "PICKUP" ? "It is being prepared. Collect it from the shop when it is ready." : o.delivery_mode === "SELF_DELIVERY" ? "The shop will deliver it directly. Share your 4-digit PIN when they arrive." : `It is being prepared. A rider will bring it${drop}.`],
    REJECTED: ["Order not accepted", `${shop} could not take your order this time. You have not been charged.`],
    READY: ["Your order is ready", o.delivery_mode === "PICKUP" ? `Collect it from ${shop}.` : `${shop} has packed it. A rider will pick it up.`],
    PICKED_UP: ["On the way", `The rider has picked up your order from ${shop}.`],
    DELIVERED: ["Delivered", `Your order from ${shop} has arrived. Tell others how it went.`],
    DELIVERY_FAILED: ["Delivery attempt failed", `The rider could not reach you for your order from ${shop}. Tap to call the shop.`],
    CANCELLED: ["Order cancelled", `Your order from ${shop} was cancelled.`],
  };
  const t = text[String(o.status)];
  if (!t) return [];
  return [{ to: o.buyer_id, key: "my_orders", type: "orders", title: t[0], body: t[1], route: `cloud-order/${o.id}`, tag: `order-${o.id}` }];
}

/** A request that starts searching (new, or handed back by a driver): ring every online driver in range with the ride-request tune. */
async function ringDrivers(t: Row, exclude: string[]): Promise<Note[]> {
  if (String(t.status) !== "SEARCHING") return [];
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/drivers_to_ring`, { method: "POST", headers: { ...restHeaders, "Content-Type": "application/json" }, body: JSON.stringify({ p_task: t.id }) });
  if (!r.ok) { console.error(`drivers_to_ring: ${r.status} ${await r.text()}`); return []; }
  const ids = ((await r.json()) as string[]).filter((d) => !exclude.includes(d));
  // Offer log (swarm_core.sql): best effort, never delays or blocks the ring.
  if (ids.length) {
    try {
      const l = await fetch(`${SUPABASE_URL}/rest/v1/rpc/log_offers`, { method: "POST", headers: { ...restHeaders, "Content-Type": "application/json" }, body: JSON.stringify({ p_task: t.id, p_drivers: ids }) });
      if (!l.ok) console.error(`log_offers: ${l.status} ${await l.text()}`);
    } catch (e) { console.error(`log_offers: ${e}`); }
  }
  const ride = t.type === "RIDE";
  const from = t.pickup_label || (ride ? "a pick-up point" : "a shop");
  const to = t.drop_label ? ` to ${t.drop_label}` : "";
  const money = t.fare ? ` · ₹${t.fare}` : "";
  const km = t.km ? ` · ${t.km} km` : "";
  return ids.map((to_) => ({ to: to_, key: "tasks", type: "ride", urgent: true, title: ride ? "New ride request" : "New delivery request", body: `${from}${to}${km}${money}. Open Bucks to accept.`, route: "home", tag: `ring-${t.id}` } as Note));
}

/** A delivery's shop team (owners and admins): who hears that a rider took it or that nobody did. */
async function toShop(t: Row, title: string, body: string): Promise<Note[]> {
  if (!t.order_id) return [];
  const o = await one("orders", `id=eq.${t.order_id}&select=listing_id`);
  if (!o) return [];
  const staff = await select<{ profile_id: string }>("listing_members", `listing_id=eq.${o.listing_id}&role=in.(OWNER,ADMIN)&select=profile_id`);
  return staff.map((s) => ({ to: s.profile_id, key: "orders", type: "orders", urgent: true, tag: `delivery-${t.id}`, title, body, route: `orders-for/${o.listing_id}` } as Note));
}

async function forTaskStatus(t: Row, old: Row | null): Promise<Note[]> {
  const ride = t.type === "RIDE";
  const nm = await names([t.driver_id, old?.driver_id].filter(Boolean) as string[]);
  const driver = nameOf(nm, t.driver_id ?? old?.driver_id);
  const pickup = t.pickup_label || (ride ? "your pick-up point" : "the shop");
  const drop = t.drop_label || "your address";
  // A ride's tap opens nothing: the rider's trip screen is already on top (a cold start restores it through
  // dispatch.resume()), and "home" would push Home, which does not show the rider's trip, over it.
  const route = ride ? "" : `delivery/${t.id}`;
  // The person who booked it hears about their trip; the driver hears about cancellations and payment on Home (DriverTripScreen).
  const note = (title: string, body: string): Note => ({ to: t.requester_id, key: "my_trips", type: "tasks", title, body, route, urgent: true, tag: `task-${t.id}` });
  const toDriver = (to: string, title: string, body: string): Note => ({ to, key: "tasks", type: "tasks", title, body, route: "home", urgent: true, tag: `task-${t.id}` });
  switch (String(t.status)) {
    case "MATCHED":
      return ride ? [note("Rider found", `${driver} is coming to ${pickup}. Share PIN ${t.pin} when they arrive.`)]
        : [note("Rider assigned", `${driver} is going to ${pickup} to pick up your order.`),
           ...(await toShop(t, `${driver} is coming to collect`, `${t.drop_label ? `Order for ${t.drop_label}. ` : ""}Hand it over with the pickup PIN on the order.`))];
    case "ARRIVED":
      return [ride ? note("Your rider is here", `${driver} is at ${pickup}. Share PIN ${t.pin} to start the trip.`) : note("Rider at the shop", `${driver} is collecting your order from ${pickup}.`)];
    case "IN_PROGRESS":
      return ride ? [] : [note("Out for delivery", `${driver} is on the way to ${drop}.`)];
    case "COMPLETED":
      // A delivery's completion also marks the order DELIVERED, which sends its own notification.
      return ride ? [note("Trip complete", `Pay ₹${t.fare} to ${driver} by UPI or cash, then confirm in the app.`)] : [];
    case "SEARCHING":
      if (old && ["MATCHED", "ARRIVED"].includes(String(old.status))) {
        const dropped = nameOf(nm, old.driver_id);
        return [note("Looking for another rider", `${dropped} could not take it. Ringing other riders nearby.`), ...(await ringDrivers(t, [old.driver_id]))];
      }
      if (old && String(old.status) === "SEARCHING") {
        // Still searching, but a fresh round (status_at moved): the shop rang again or chose a rider (reassign_delivery), or a chosen
        // rider's exclusive window ended and the request widened (expire_tasks). Whoever had it alone was already rung.
        if (String(old.status_at) === String(t.status_at)) return [];
        const exclude = old.exclusive_until && !t.exclusive_until && old.preferred_rider ? [String(old.preferred_rider)] : [];
        return ringDrivers(t, exclude);
      }
      return ringDrivers(t, []);
    case "NO_DRIVER":
      // Nobody took a shop's delivery in time: the shop can ring again or send its own rider; the buyer hears it's being sorted.
      return ride || !t.order_id ? [] : [note("Finding a rider", "No rider took your order yet. The shop is arranging delivery."),
        ...(await toShop(t, "No rider took a delivery", `${t.drop_label || "An order"}: ring again or send your own rider.`))];
    case "CANCELLED":
      // The customer cancelled: tell the driver who was on the way.
      return old?.driver_id ? [toDriver(old.driver_id, ride ? "Trip cancelled" : "Delivery cancelled", "The customer cancelled. Stay online for the next one.")] : [];
    case "PAID":
      return t.driver_id ? [toDriver(t.driver_id, "Payment confirmed", `The customer marked ₹${t.fare} as paid${t.paid_with ? ` by ${String(t.paid_with).toLowerCase()}` : ""}.`)] : [];
    default:
      return [];
  }
}

async function forSyncRequest(s: Row): Promise<Note[]> {
  if (s.status !== "PENDING") return [];
  const who = nameOf(await names([s.requester_id]), s.requester_id);
  return [{ to: s.addressee_id, key: "sync_requests", type: "social", title: `${who} wants to sync`, body: "Open Sync to accept, or just ignore it.", route: "sync", open: `person/${s.requester_id}`, tag: `sync-${s.requester_id}` }];
}

async function forSyncAccepted(s: Row, old: Row | null): Promise<Note[]> {
  if (s.status !== "ACCEPTED" || old?.status === "ACCEPTED") return [];
  const who = nameOf(await names([s.addressee_id]), s.addressee_id);
  return [{ to: s.requester_id, key: "sync_requests", type: "social", title: `${who} synced with you`, body: "You can now message each other and see each other's posts and Moments.", route: "sync", open: `person/${s.addressee_id}`, tag: `sync-${s.addressee_id}` }];
}

async function forMoment(m: Row): Promise<Note[]> {
  const a = m.author_id;
  const syncs = await select<{ requester_id: string; addressee_id: string }>("syncs", `status=eq.ACCEPTED&or=(requester_id.eq.${a},addressee_id.eq.${a})&select=requester_id,addressee_id&limit=${MOMENT_FANOUT_CAP}`);
  let people = syncs.map((s) => (s.requester_id === a ? s.addressee_id : s.requester_id));
  if (m.audience === "CLOSE") {
    const close = new Set((await select<{ friend_id: string }>("close_friends", `profile_id=eq.${a}&select=friend_id`)).map((c) => c.friend_id));
    people = people.filter((p) => close.has(p));
  }
  if (people.length === 0) return [];
  const muted = new Set((await select<{ profile_id: string }>("moment_mutes", `muted_id=eq.${a}&profile_id=${inList(people)}&select=profile_id`)).map((x) => x.profile_id));
  const author = nameOf(await names([a]), a);
  const body = String(m.caption ?? "").trim() || (m.media_type === "VIDEO" ? "A new video. It disappears in 24 hours." : "A new photo. It disappears in 24 hours.");
  return people.filter((p) => !muted.has(p)).slice(0, MOMENT_FANOUT_CAP)
    .map((p) => ({ to: p, key: "moments", type: "social", title: `${author} posted a moment`, body, route: `moments/${a}`, tag: `moment-${a}` }));
}

// A store or pro posts as itself: everyone who synced with the listing hears about it (the post also lands in their Feed).
async function forListingPost(p: Row): Promise<Note[]> {
  if (!p.listing_id || p.deleted_at) return [];
  const l = await one<{ title: string; status: string }>("listings", `id=eq.${p.listing_id}&select=title,status`);
  if (!l || l.status !== "LIVE") return [];
  const followers = await select<{ profile_id: string }>("listing_syncs", `listing_id=eq.${p.listing_id}&select=profile_id&limit=${MOMENT_FANOUT_CAP}`);
  const people = followers.map((f) => f.profile_id).filter((id) => id !== p.author_id);
  if (people.length === 0) return [];
  const blocks = await select<{ blocker_id: string }>("blocks", `blocked_id=eq.${p.author_id}&blocker_id=${inList(people)}&select=blocker_id`);
  const blocked = new Set(blocks.map((b) => b.blocker_id));
  const media = Array.isArray(p.media) ? (p.media as Row[]) : [];
  const body = String(p.body ?? "").trim().slice(0, 140) || (media.some((m) => String(m.mime ?? "").startsWith("video/")) ? "Posted a video" : media.length > 0 ? "Posted a photo" : "New post");
  return people.filter((id) => !blocked.has(id)).map((to) => ({ to, key: "moments", type: "social", title: `${l.title} posted`, body, route: `post/${p.id}`, tag: `lpost-${p.id}` } as Note));
}

async function forComment(c: Row): Promise<Note[]> {
  const post = await one<{ author_id: string; deleted_at: string | null }>("posts", `id=eq.${c.post_id}&select=author_id,deleted_at`);
  if (!post || post.deleted_at || post.author_id === c.author_id) return [];
  const who = nameOf(await names([c.author_id]), c.author_id);
  return [{ to: post.author_id, key: "comments", type: "social", title: `${who} commented on your post`, body: String(c.body ?? ""), route: `post/${c.post_id}`, tag: `post-${c.post_id}` }];
}

// An up-vote on my post. The database trigger also writes the in-app row and skips repeats within a day.
async function forLike(v: Row, old: Row | null): Promise<Note[]> {
  if (v.vote !== 1 || old?.vote === 1) return [];
  const post = await one<{ author_id: string; body: string; deleted_at: string | null }>("posts", `id=eq.${v.post_id}&select=author_id,body,deleted_at`);
  if (!post || post.deleted_at || post.author_id === v.profile_id) return [];
  const who = nameOf(await names([v.profile_id]), v.profile_id);
  return [{ to: post.author_id, key: "comments", type: "social", title: `${who} recommended your post`, body: String(post.body ?? "").slice(0, 120), route: `post/${v.post_id}`, tag: `like-${v.post_id}-${v.profile_id}` }];
}

// A reaction to my moment (a plain view has no reaction and says nothing).
async function forReaction(v: Row, old: Row | null): Promise<Note[]> {
  const reaction = String(v.reaction ?? "");
  if (!reaction || old?.reaction === reaction) return [];
  const m = await one<{ author_id: string }>("moments", `id=eq.${v.moment_id}&select=author_id`);
  if (!m || m.author_id === v.viewer_id) return [];
  const who = nameOf(await names([v.viewer_id]), v.viewer_id);
  return [{ to: m.author_id, key: "moments", type: "social", title: `${who} reacted ${reaction} to your moment`, body: "Your moment is up for 24 hours.", route: "feed", open: `moments/${m.author_id}`, tag: `reaction-${v.moment_id}-${v.viewer_id}` }];
}

const NOTE_META: Record<string, { key: NotifyKey; type: Kind; urgent?: boolean }> = {
  SYNC_AUTO: { key: "sync_requests", type: "social" },
  PAGE_SYNC_REQUEST: { key: "sync_requests", type: "social" },
  PAGE_SYNC_ACCEPTED: { key: "sync_requests", type: "social" },
  BOOKING_OFFER: { key: "tasks", type: "tasks", urgent: true },
  BOOKING_DECLINED: { key: "my_trips", type: "tasks", urgent: true },
  BOOKING_CONFIRMED: { key: "my_trips", type: "tasks", urgent: true },
  BOOKING_COMPLETED: { key: "my_trips", type: "tasks", urgent: true },
  BOOKING_CANCELLED: { key: "tasks", type: "tasks", urgent: true },
  ORDER_REMIND: { key: "orders", type: "order_ring", urgent: true },
  ORDER_READY: { key: "tasks", type: "ride", urgent: true },
  ORDER_RESILIENCE: { key: "my_orders", type: "orders", urgent: true },
  LISTING_PAUSED: { key: "orders", type: "orders", urgent: true },
  RIDE_WAVE: { key: "tasks", type: "ride", urgent: true },
  TASK_NUDGE: { key: "tasks", type: "ride", urgent: true },
  PRO: { key: "my_orders", type: "orders", urgent: true },
  // nudity_flags.sql: a chat media ban started or was lifted (the person's own account notice).
  CHAT_MEDIA_BAN: { key: "messages", type: "messages" },
};

/** Phase 1b / Phase 2 notices stored directly in `notifications` (page sync requests, booking offers/updates). */
function forNotification(n: Row): Note[] {
  const meta = NOTE_META[String(n.kind ?? "")];
  if (!meta || !n.profile_id || !n.title) return [];
  const route = String(n.route ?? "");
  return [{
    to: String(n.profile_id), key: meta.key, type: meta.type, urgent: meta.urgent,
    title: String(n.title), body: String(n.body ?? ""), route, open: n.open_route ? String(n.open_route) : undefined,
    tag: (route ? `note-${route}` : `note-${n.id ?? Date.now()}`).slice(0, 60),
  }];
}

// ---------- settings: on/off per kind, quiet hours in Asia/Kolkata ----------

interface Settings { notify: Record<string, unknown> | null; quiet_hours: { from?: string; to?: string } | null }

function wants(s: Settings | undefined, key: NotifyKey): boolean {
  if (key === "safety") return true;   // SOS and "Are you OK?" can't be switched off
  const v = s?.notify?.[key];
  return typeof v === "boolean" ? v : key !== "offers";   // same defaults as user_settings.notify (schema.sql, push.sql)
}
function minutesOf(hhmm: unknown): number | null {
  const m = /^(\d{1,2}):(\d{2})$/.exec(String(hhmm ?? "").trim());
  if (!m) return null;
  const h = Number(m[1]), mi = Number(m[2]);
  return h > 23 || mi > 59 ? null : h * 60 + mi;
}
function nowInKolkata(): number {
  const parts = new Intl.DateTimeFormat("en-GB", { timeZone: "Asia/Kolkata", hour: "2-digit", minute: "2-digit", hour12: false }).formatToParts(new Date());
  const h = Number(parts.find((p) => p.type === "hour")?.value ?? 0) % 24;
  const m = Number(parts.find((p) => p.type === "minute")?.value ?? 0);
  return h * 60 + m;
}
function inQuietHours(s: Settings | undefined): boolean {
  const from = minutesOf(s?.quiet_hours?.from), to = minutesOf(s?.quiet_hours?.to);
  if (from === null || to === null || from === to) return false;
  const now = nowInKolkata();
  return from < to ? now >= from && now < to : now >= from || now < to;   // "22:00" -> "07:00" wraps midnight
}

// ---------- FCM HTTP v1 ----------

let cachedToken: { value: string; expiresAt: number } | null = null;

function b64url(input: string | ArrayBuffer): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : new Uint8Array(input);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
function pemToDer(pem: string): ArrayBuffer {
  const b64 = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s+/g, "");
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out.buffer;
}

/** OAuth2 access token for the service account: a self-signed RS256 JWT exchanged at Google's token endpoint, cached 50 minutes. */
async function accessToken(sa: ServiceAccount): Promise<string> {
  if (cachedToken && cachedToken.expiresAt > Date.now()) return cachedToken.value;
  const tokenUri = sa.token_uri || "https://oauth2.googleapis.com/token";
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = b64url(JSON.stringify({ iss: sa.client_email, scope: "https://www.googleapis.com/auth/firebase.messaging", aud: tokenUri, iat: now, exp: now + 3600 }));
  const key = await crypto.subtle.importKey("pkcs8", pemToDer(sa.private_key), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${header}.${claims}`));
  const assertion = `${header}.${claims}.${b64url(signature)}`;
  const r = await fetch(tokenUri, { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }) });
  if (!r.ok) throw new Error(`Google OAuth ${r.status}: ${await r.text()}`);
  const j = await r.json();
  cachedToken = { value: j.access_token, expiresAt: Date.now() + 50 * 60 * 1000 };
  return j.access_token;
}

// "apns_key": FCM refused an iPhone token because Firebase holds no valid APNs key (THIRD_PARTY_AUTH_ERROR). Every iPhone push fails
// the same way until the key is uploaded, so it is counted on its own and shows in the reply pg_net stores (net._http_response).
type SendResult = "sent" | "gone" | "failed" | "apns_key";

// The category ids the iOS app registers (ios/Sources/BucksCore/Push.swift PushKind.categoryId), by note type.
const APNS_CATEGORY: Record<string, string> = { messages: "bucks_messages", orders: "bucks_orders", order_ring: "bucks_order_ring", tasks: "bucks_trips", ride: "bucks_ride_request", call: "bucks_calls", social: "bucks_social" };
const APNS_COLLAPSE_MAX = 64;   // bytes; APNs rejects a longer apns-collapse-id with 400 BadCollapseId

// iPhones: a data-only message does not show in the background there, so they also get an alert. The app reads the same data keys on tap.
// Needs the APNs auth key (.p8) uploaded in the Firebase console (Project settings > Cloud Messaging), or FCM answers 401 for iOS tokens.
function apnsFor(n: Note, quiet: boolean) {
  // "ride": a new request ringing a driver; "order_ring": a new/assigned/reminded shop order; "call": incoming voice/video call.
  const ttl = n.type === "call" ? 45 : n.type === "ride" ? 120 : n.type === "order_ring" ? 300 : n.type === "tasks" ? 900 : 86400;
  const collapse = n.tag && new TextEncoder().encode(n.tag).length <= APNS_COLLAPSE_MAX ? { "apns-collapse-id": n.tag } : {};
  const sound = n.type === "call" ? "call_ring.wav" : (n.type === "ride" || n.type === "order_ring") ? "ride_request.wav" : "default";
  return {
    headers: { "apns-push-type": "alert", "apns-priority": quiet ? "5" : "10", "apns-expiration": String(Math.floor(Date.now() / 1000) + ttl), ...collapse },
    payload: {
      aps: {
        alert: { title: n.title, body: n.body },
        "thread-id": n.type,
        category: quiet ? "bucks_quiet" : APNS_CATEGORY[n.type] ?? "bucks_social",
        "interruption-level": quiet ? "passive" : (n.type === "tasks" || n.type === "ride" || n.type === "order_ring" || n.type === "call") ? "time-sensitive" : "active",
        ...(quiet ? {} : { sound }),
      },
    },
  };
}

async function sendOne(sa: ServiceAccount, bearer: string, token: string, platform: string, n: Note, quiet: boolean): Promise<SendResult> {
  const message = {
    token,
    ...(platform === "ios" ? { apns: apnsFor(n, quiet) } : {}),
    android: { priority: quiet ? "normal" : "high", direct_boot_ok: !quiet && ["call", "ride", "order_ring"].includes(n.type), ttl: n.type === "call_cancel" ? "30s" : n.type === "call" ? "45s" : n.type === "ride" ? "120s" : n.type === "order_ring" ? "300s" : n.type === "tasks" ? "900s" : "86400s", ...(n.tag ? { collapse_key: n.tag } : {}) },
    data: { type: n.type, title: n.title, body: n.body, route: n.route, ...(n.open ? { open: n.open } : {}), quiet: quiet ? "true" : "false" },
  };
  const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
    method: "POST", headers: { Authorization: `Bearer ${bearer}`, "Content-Type": "application/json" }, body: JSON.stringify({ message }),
  });
  if (r.ok) return "sent";
  const text = await r.text();
  // The phone uninstalled the app or FCM retired the token: forget it.
  if ((r.status === 404 && text.includes("UNREGISTERED")) || (r.status === 400 && /not a valid FCM registration token|INVALID_ARGUMENT/.test(text) && text.includes("token"))) return "gone";
  if (platform === "ios" && text.includes("THIRD_PARTY_AUTH_ERROR")) {
    console.error("FCM refused an iPhone push (THIRD_PARTY_AUTH_ERROR): upload the APNs auth key in Firebase > Project settings > Cloud Messaging (docs/PUSH_SETUP.md)");
    return "apns_key";
  }
  console.error(`FCM ${r.status} for ${n.type}/${n.route}: ${text.slice(0, 300)}`);
  return "failed";
}

async function deliver(notes: Note[]): Promise<Row> {
  if (notes.length === 0) return { recipients: 0, sent: 0 };
  const people = [...new Set(notes.map((n) => n.to))];
  const settings = new Map((await select<Settings & { profile_id: string }>("user_settings", `profile_id=${inList(people)}&select=profile_id,notify,quiet_hours`)).map((s) => [s.profile_id, s]));
  const wanted = notes.filter((n) => wants(settings.get(n.to), n.key));
  if (wanted.length === 0) return { recipients: people.length, sent: 0, skipped: "everyone turned this off" };
  const tokens = await select<{ token: string; profile_id: string; platform: string }>("device_tokens", `profile_id=${inList([...new Set(wanted.map((n) => n.to))])}&select=token,profile_id,platform`);
  if (tokens.length === 0) return { recipients: people.length, sent: 0, skipped: "no phones registered" };
  const sa = JSON.parse(FCM_SERVICE_ACCOUNT) as ServiceAccount;
  const bearer = await accessToken(sa);
  const jobs: { token: string; platform: string; note: Note; quiet: boolean }[] = [];
  for (const n of wanted) {
    const quiet = !n.urgent && inQuietHours(settings.get(n.to));
    for (const t of tokens) if (t.profile_id === n.to && (!n.androidOnly || t.platform === "android")) jobs.push({ token: t.token, platform: t.platform, note: n, quiet });
  }
  if (jobs.length === 0) return { recipients: people.length, phones: 0, sent: 0 };
  let sent = 0, failed = 0, apnsKey = 0;
  const gone: string[] = [];
  for (let i = 0; i < jobs.length; i += BATCH) {
    const results = await Promise.all(jobs.slice(i, i + BATCH).map((j) => sendOne(sa, bearer, j.token, j.platform, j.note, j.quiet).catch((e) => { console.error(e); return "failed" as SendResult; })));
    results.forEach((res, k) => { if (res === "sent") sent++; else if (res === "gone") gone.push(jobs[i + k].token); else { failed++; if (res === "apns_key") apnsKey++; } });
  }
  if (gone.length > 0) await remove("device_tokens", `token=${inList([...new Set(gone)])}`);
  return { recipients: people.length, phones: jobs.length, sent, failed, removed_tokens: gone.length, ...(apnsKey ? { apns_key_missing: apnsKey } : {}) };
}

// ---------- HTTP entry point ----------

function json(body: Row, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}
async function webhookSecret(): Promise<string> {
  if (ENV_SECRET) return ENV_SECRET;
  if (dbSecret && dbSecret.until > Date.now()) return dbSecret.value;
  const row = await one<{ value: string }>("push_config", "key=eq.webhook_secret&select=value").catch(() => null);
  dbSecret = { value: row?.value ?? "", until: Date.now() + 300_000 };
  return dbSecret.value;
}
async function sameSecret(given: string | null): Promise<boolean> {
  const SECRET = await webhookSecret();
  if (!SECRET || !given || given.length !== SECRET.length) return false;
  let diff = 0;
  for (let i = 0; i < SECRET.length; i++) diff |= SECRET.charCodeAt(i) ^ given.charCodeAt(i);
  return diff === 0;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "POST {table, type, record, old_record} with the x-bucks-secret header" }, 405);
  if (!(await sameSecret(req.headers.get("x-bucks-secret")))) return json({ error: "forbidden" }, 403);
  if (!SUPABASE_URL || !SERVICE_KEY) return json({ error: "SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing" }, 500);
  if (!FCM_SERVICE_ACCOUNT) return json({ error: "FCM_SERVICE_ACCOUNT secret is not set (see docs/PUSH_SETUP.md)" }, 500);
  let ev: DbEvent;
  try { ev = await req.json(); } catch { return json({ error: "body is not JSON" }, 400); }
  if (!ev || typeof ev.table !== "string" || typeof ev.type !== "string" || !ev.record || typeof ev.record !== "object") return json({ error: "expected {table, type, record}" }, 400);
  try {
    const notes = await plan(ev);
    const result = await deliver(notes);
    return json({ ok: true, table: ev.table, type: ev.type, ...result });
  } catch (e) {
    console.error(e);
    return json({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
