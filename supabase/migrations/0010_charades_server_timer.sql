-- Server-side Anlat Bakalım turn recovery.
-- Runs entirely inside Postgres; no client or service-role secret is needed.
create extension if not exists pg_cron with schema pg_catalog;

grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

create or replace function public.advance_expired_charades_turns()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions%rowtype;
  v_ids text[];
  v_idx integer;
  v_next_id uuid;
  v_next_team integer;
  v_card public.charades_deck%rowtype;
  v_next_turn_count integer;
  v_active_count integer;
  v_max_turns integer;
  v_step integer;
  v_player_total integer;
  v_processed integer := 0;
begin
  -- Lock due sessions so overlapping cron runs or client recovery calls
  -- cannot advance the same turn twice.
  for v_session in
    select gs.*
    from public.game_sessions gs
    where gs.game_key = 'charades'
      and gs.state->>'phase' = 'playing'
      and (
        (gs.state->>'turn_ends_at')::timestamptz <= now()
        or not exists (
          select 1
          from public.room_players rp
          where rp.room_id = gs.room_id
            and rp.user_id = (gs.state->>'current_player_id')::uuid
            and rp.is_connected
            and rp.last_seen_at >= now() - interval '60 seconds'
        )
      )
    order by (gs.state->>'turn_ends_at')::timestamptz
    limit 100
    for update of gs skip locked
  loop
    v_ids := array(select jsonb_array_elements_text(v_session.state->'player_order'));
    v_player_total := coalesce(array_length(v_ids, 1), 0);

    select count(*) into v_active_count
    from public.room_players rp
    where rp.room_id = v_session.room_id
      and rp.user_id::text = any(v_ids)
      and rp.is_connected
      and rp.last_seen_at >= now() - interval '60 seconds';

    v_max_turns := v_active_count * 2;
    v_next_turn_count := coalesce((v_session.state->>'turn_count')::integer, 0) + 1;

    if v_player_total = 0 or v_active_count < 2
       or v_next_turn_count >= v_max_turns then
      update public.game_sessions
      set state = state || jsonb_build_object(
            'phase', 'finished',
            'turn_count', v_next_turn_count,
            'max_turns', v_max_turns,
            'turn_ends_at', now()
          ),
          updated_at = now()
      where room_id = v_session.room_id;

      update public.rooms set status = 'finished'
      where id = v_session.room_id;
      v_processed := v_processed + 1;
      continue;
    end if;

    v_idx := coalesce((v_session.state->>'turn_index')::integer, 0);
    v_next_id := null;

    for v_step in 1..v_player_total loop
      v_idx := (v_idx + 1) % v_player_total;
      v_next_id := v_ids[v_idx + 1]::uuid;

      exit when exists (
        select 1
        from public.room_players rp
        where rp.room_id = v_session.room_id
          and rp.user_id = v_next_id
          and rp.is_connected
          and rp.last_seen_at >= now() - interval '60 seconds'
      );

      v_next_id := null;
    end loop;

    if v_next_id is null then
      update public.game_sessions
      set state = state || jsonb_build_object(
            'phase', 'finished',
            'turn_count', v_next_turn_count,
            'max_turns', v_max_turns,
            'turn_ends_at', now()
          ),
          updated_at = now()
      where room_id = v_session.room_id;

      update public.rooms set status = 'finished'
      where id = v_session.room_id;
      v_processed := v_processed + 1;
      continue;
    end if;

    v_next_team := case when (v_idx % 2) = 0 then 1 else 2 end;
    select * into v_card from public.charades_deck order by random() limit 1;

    insert into public.charades_private_cards(
      room_id, user_id, target_word, forbidden_words, category
    )
    values (
      v_session.room_id, v_next_id,
      v_card.target_word, v_card.forbidden_words, v_card.category
    )
    on conflict (room_id, user_id) do update
    set target_word = excluded.target_word,
        forbidden_words = excluded.forbidden_words,
        category = excluded.category,
        updated_at = now();

    update public.game_sessions
    set state = state || jsonb_build_object(
          'turn_index', v_idx,
          'current_player_id', v_next_id,
          'current_team', v_next_team,
          'turn_started_at', now(),
          'turn_ends_at', now() + interval '60 seconds',
          'turn_count', v_next_turn_count,
          'max_turns', v_max_turns,
          'round_number', (v_session.state->>'round_number')::integer + 1,
          'correct_count', 0
        ),
        current_round = v_idx + 1,
        updated_at = now()
    where room_id = v_session.room_id;

    v_processed := v_processed + 1;
  end loop;

  return v_processed;
end;
$$;

-- This function is intentionally unavailable to app users. The scheduled
-- database job runs as the postgres role that owns the migration.
revoke all on function public.advance_expired_charades_turns() from public, anon, authenticated;

-- Supabase Cron supports sub-minute schedules on supported Postgres versions.
-- Reusing the same job name makes this migration safe to re-apply.
select cron.schedule(
  'oda-charades-turn-advance',
  '10 seconds',
  $job$select public.advance_expired_charades_turns();$job$
);
