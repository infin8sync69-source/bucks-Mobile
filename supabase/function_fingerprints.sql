-- READ-ONLY. One line per function in public (extension functions left out): its signature and a fingerprint of its body, with comments
-- and whitespace ignored. Run it on the live project and on a database built from this repository, then diff the two outputs: any
-- line that differs is a function the next apply_all.sh would change on live (or one that exists on only one side).
--
--   psql "$LIVE_URL"  -X -At -f supabase/function_fingerprints.sql > live.txt
--   psql "$LOCAL_URL" -X -At -f supabase/function_fingerprints.sql > repo.txt     -- after supabase/tests/run_all.sh-style build
--   diff repo.txt live.txt
--
-- Before running apply_all.sh on live, port into the repository every change that was made on live only (2026-12-08: the extra food
-- categories in service_for_category), or the run puts the repository's older version back.
select replace(p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')', 'extensions.', '') || ' '
       || left(md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')) || p.prosecdef::text
                   || coalesce(array_to_string(p.proconfig, ','), '')), 12)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
order by 1;
