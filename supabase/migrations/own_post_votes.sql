revoke execute on function public.can_vote_post(uuid) from public, anon;
grant execute on function public.can_vote_post(uuid) to authenticated;
