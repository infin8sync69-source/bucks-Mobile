# Bucks LiveKit Calling Server ($0/mo Self-Hosted)

Open-source WebRTC SFU + built-in TURN for Bucks Mobile **1:1 voice & video calling** (Android Kotlin + iOS Swift).

## 1. Free VPS (Oracle Cloud Always Free — Ampere A1)
- 2–4 ARM vCPUs, 12–24 GB RAM, 10 TB/mo egress, static public IPv4.
- Open these ports in both **OCI VCN Security List** and **OS firewall (`ufw` / `iptables`)**:
  - `TCP 80`, `TCP 443` (Caddy TLS + WSS signaling)
  - `TCP 7881` (WebRTC TCP fallback)
  - `UDP 3478`, `TCP 5349` (built-in TURN / TLS)
  - `UDP 50000–60000` (RTP/RTCP media)

## 2. DNS
- `A` record: `livekit.yourdomain.com` → VPS public IP
- `A` record: `turn.yourdomain.com` → VPS public IP

## 3. Generate Credentials & Launch
```bash
API_KEY="bucks$(openssl rand -hex 6)"
API_SECRET="$(openssl rand -hex 32)"
sed -i "s/REPLACE_WITH_API_KEY/$API_KEY/; s/REPLACE_WITH_API_SECRET/$API_SECRET/; s/REPLACE_WITH_TURN_DOMAIN/turn.yourdomain.com/" livekit.yaml
sed -i "s/REPLACE_WITH_DOMAIN/livekit.yourdomain.com/" Caddyfile
docker compose up -d
```

## 4. Wire Into Supabase (`call-token` Edge Function)
```bash
psql "$DATABASE_URL" -f ../../supabase/migrations/calls.sql
supabase secrets set LIVEKIT_URL="wss://livekit.yourdomain.com" LIVEKIT_API_KEY="$API_KEY" LIVEKIT_API_SECRET="$API_SECRET"
supabase functions deploy call-token --no-verify-jwt
```

Never embed `LIVEKIT_API_SECRET` in Android or iOS builds. Only `call-token` signs room tokens.
