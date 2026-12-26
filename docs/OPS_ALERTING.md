# Bucks — Production Ops Alerting & Staging Runbook (Phase 3.7)

Four signals to catch silent outages before merchants, drivers, or customers notice. Run these checks daily (or wire into a scheduled GitHub Action / Supabase log drain).

## 1. `pg_net` Push Delivery Failures (last 24h)
Detects dropped FCM/APNs push notifications (e.g., expired `FCM_SERVICE_ACCOUNT` or `notify` Edge Function 5xx).
```sql
select
  count(*) filter (where status_code >= 400 or error_msg is not null) as failed,
  count(*) as total,
  round(100.0 * count(*) filter (where status_code >= 400 or error_msg is not null) / nullif(count(*), 0), 2) as fail_pct
from net._http_response
where created > now() - interval '24 hours';
```
**Alert threshold:** `fail_pct > 2%` or `failed >= 10` in any 15-minute window.

## 2. `cron.job` Health (Resilience & Order Escalation)
Confirms background order timeouts, driver rings, and resilience watchers actually execute cleanly.
```sql
select j.jobname, j.schedule, j.active,
       d.status, d.return_message, d.start_time
from cron.job j
left join lateral (
  select status, return_message, start_time
  from cron.job_run_details r
  where r.jobid = j.jobid
  order by start_time desc
  limit 1
) d on true
order by j.jobname;
```
**Alert threshold:** `active = false` on `bucks-escalate-orders` or `bucks-watch-resilience`, or latest `status = 'failed'`, or `start_time < now() - interval '10 minutes'`.

## 3. Edge Function 5xx / Token Errors
Monitor in **Supabase Dashboard -> Edge Functions -> Logs** (or via Management API):
- `call-token`: alert on any `5xx` or sustained `401` spike (`>5%` over 5 min — signals Firebase JWKS or secret mismatch).
- `notify`: alert on any `403` from internal cron or `5xx` from FCM.

## 4. Call & LiveKit Setup Rate (last 24h)
Tracks whether voice/video calls move from `RINGING` to `ANSWERED` vs failing/timing out or getting stuck.
```sql
select
  status,
  count(*) as calls,
  round(100.0 * count(*) / nullif(sum(count(*)) over (), 0), 1) as pct
from public.calls
where created_at > now() - interval '24 hours'
group by status
order by calls desc;
```
Also verify zero stuck calls older than 2 hours:
```sql
select count(*) as stuck_answered
from public.calls
where status = 'ANSWERED'
  and coalesce(answered_at, created_at) < now() - interval '2 hours';
```

## Staging Project Checklist
Before enabling Town #1 payments or automated migrations:
1. Create a separate `bucks-staging` Supabase project (`ap-south-1`).
2. Add GitHub Environment `staging` with `SUPABASE_ACCESS_TOKEN`, `SUPABASE_PROJECT_REF`, and `LIVEKIT_*` test secrets.
3. Run `.github/workflows/deploy-backend.yml` against `staging` first (`dry_run: true` → inspect → `dry_run: false`), verify smoke test, then run against `production`.
4. Never point TestFlight / Play Closed testing builds at staging without a distinct bundle label and version gate.
