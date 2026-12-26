-- Publish Anlat Bakalim score changes to Supabase Realtime.
-- Without this, other players only see score changes on their next game-state refresh.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'charades_scores'
  ) then
    alter publication supabase_realtime add table public.charades_scores;
  end if;
end;
$$;
