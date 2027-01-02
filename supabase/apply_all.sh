#!/usr/bin/env bash
# Applies the whole Bucks database, schema.sql and every migration, in the one order that is safe. Use this for the first install and for
# every later change; never paste schema.sql (or one migration) into the SQL Editor on a live project: schema.sql drops every policy,
# re-grants full privileges and brings back older versions of functions, and only the migrations after it put things right again.
#
#   DATABASE_URL='postgresql://postgres:<password>@db.<ref>.supabase.co:5432/postgres' supabase/apply_all.sh
#   supabase/apply_all.sh --print-order      # list the files in the order they would run, connect to nothing
#
# DATABASE_URL must be the direct connection (port 5432) or the session pooler, not the transaction pooler (port 6543), because the whole run
# is one transaction and sets a session setting. If any file fails nothing is changed. The run holds locks on most tables for a few seconds:
# do it when the app is quiet. It never runs supabase/pilot_test_settings.sql (test projects only) and never touches storage files.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Order matters: each file uses tables, columns and functions from the files before it (services.sql before studio.sql, which adds assets
# to the service rules; every function is defined in exactly one file, supabase/README.md).
files=(
  schema.sql
  migrations/manage.sql
  migrations/owner_read.sql
  migrations/commerce.sql
  migrations/discover.sql
  migrations/jobs.sql
  migrations/dispatch.sql
  migrations/social-extras.sql
  migrations/contact_links.sql
  migrations/services.sql
  migrations/studio.sql
  migrations/push.sql
  migrations/notifications.sql
  migrations/interactions.sql
  migrations/ring_drivers.sql
  migrations/product_feedback.sql
  migrations/ecommerce.sql
  migrations/trust_phase0.sql
  migrations/page_types.sql
  migrations/catalogue_tab.sql
  migrations/showcase_docs.sql
  migrations/cancellation.sql
  migrations/hardening_dispatch.sql
  migrations/review_fixes.sql
  migrations/pilot_grants.sql
  migrations/review_merge.sql
  migrations/hardening_platform.sql
  migrations/social_safety.sql
  migrations/feedback_board.sql
  migrations/profile_media.sql
  migrations/own_post_votes.sql
  migrations/pro_profile.sql
  migrations/delivery_assignment.sql
  migrations/search_quality.sql
  migrations/address_pin.sql
  migrations/places.sql
  migrations/map_guardrails.sql
  migrations/social_lenses.sql
  migrations/explore.sql
  migrations/profile_details.sql
  migrations/report_more_kinds.sql
  migrations/search_path_fixes.sql
  migrations/onboarding_v2.sql
  migrations/security_hardening.sql
  migrations/job_notifications.sql
  migrations/checkout_safety.sql
  migrations/guardian_gate.sql
  migrations/map_recommended.sql
  migrations/billing.sql
  migrations/risk_hardening.sql
  migrations/legal_hold.sql
  migrations/review_accounts.sql
  migrations/trip_safety.sql
  migrations/swarm_core.sql
  migrations/content_screen.sql
  migrations/swarm_phase1.sql
  migrations/launch_open_listings.sql
  migrations/search_quality2.sql
  migrations/search_lexicon_learned.sql
  migrations/discovery_log.sql
  migrations/demand_loop.sql
  migrations/social_phase1b.sql
  migrations/discovery_phase1b.sql
  migrations/fleet_phase2.sql
  migrations/global_countries.sql
  migrations/intent_tier1.sql
  migrations/ai_cloud.sql
  migrations/auto_verify.sql
  migrations/listing_activity.sql
  migrations/ride_picker.sql
  migrations/parity_and_activity_fixes.sql
  migrations/catalogue_csv_bulk.sql
  migrations/delivery_2wheeler_pricing.sql
  migrations/calls.sql
  migrations/group_calls.sql
  migrations/e2ee_keys.sql
  migrations/pro_razorpay.sql
  migrations/business_alerts.sql
  migrations/pro_single_plan.sql
  migrations/marketplace_resilience.sql
  migrations/order_ring_alerts.sql
  migrations/delivery_p1.sql
  migrations/business_profile_docs.sql
  migrations/locality_readiness.sql
  migrations/post_creation_p1.sql
  migrations/referral_invites.sql
  migrations/referral_engine.sql
  migrations/invite_by_ref.sql
  migrations/order_issue_resolve.sql
  migrations/agent_catalogue.sql
  migrations/order_payment_and_hardening.sql
  migrations/social_wave.sql
  migrations/post_recommenders.sql
  migrations/map_overview.sql
  migrations/call_media_keys.sql
  migrations/nudity_flags.sql
  migrations/chat_e2ee.sql
)

case "${1:-}" in
  --print-order|--dry-run|-n)
    i=1; for f in "${files[@]}"; do
      printf '%2d. supabase/%s%s\n' "$i" "$f" "$([ -f "$here/$f" ] || echo '   (missing)')"; i=$((i + 1))
    done
    exit 0 ;;
  -h|--help)
    sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  "") ;;
  *) echo "unknown option: $1 (use --print-order or --help)" >&2; exit 2 ;;
esac

missing=0
for f in "${files[@]}"; do [ -f "$here/$f" ] || { echo "missing supabase/$f" >&2; missing=1; }; done
[ "$missing" -eq 0 ] || exit 1
: "${DATABASE_URL:?set DATABASE_URL to the direct or session-pooler connection string}"
command -v psql >/dev/null || { echo "psql is not installed" >&2; exit 1; }

# One transaction, stop at the first error, and lift schema.sql's re-run guard for this session only. Every function is defined once, where
# something first needs it, so a SQL function can be created before a column or table it reads exists (a later file adds it): bodies are
# checked when called, as pg_restore does, and tests/catalog_assertions.sql checks every SQL function body against the finished schema.
args=(-X -q -v ON_ERROR_STOP=1 --single-transaction -c "set bucks.allow_schema_rerun = 'on'" -c "set check_function_bodies = off")
for f in "${files[@]}"; do args+=(-f "$here/$f"); done
echo "Applying ${#files[@]} files from $here ..."
psql "$DATABASE_URL" "${args[@]}"
echo "Done. Check the result with: psql \"\$DATABASE_URL\" -X -f supabase/tests/catalog_assertions.sql   and   supabase/launch_checklist.sql"
