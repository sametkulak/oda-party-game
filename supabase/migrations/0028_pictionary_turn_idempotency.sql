-- Prevent duplicate finish requests from advancing more than one Pictionary turn.
-- Every client must identify the turn it is trying to finish. Once another client
-- advances that turn, late requests become harmless no-ops.

drop function if exists public.finish_pictionary_turn(uuid);

create function public.finish_pictionary_turn(
  p_room_id uuid,
  p_expected_turn_number integer
) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.game_sessions%rowtype;
  ids text[];
  next_id uuid;
  next_word public.drawing_word_bank%rowtype;
  next_turn integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into s
  from public.game_sessions
  where room_id = p_room_id and game_key = 'pictionary'
  for update;

  if not found then
    raise exception 'pictionary_session_not_found';
  end if;

  if s.state->>'phase' <> 'playing' then
    return;
  end if;

  -- A second client may still be sending the finish request for the previous
  -- turn. Never let that stale request finish the newly-started turn.
  if (s.state->>'turn_number')::integer <> p_expected_turn_number then
    return;
  end if;

  if now() < (s.state->>'turn_ends_at')::timestamptz
    and not exists (
      select 1
      from public.room_players rp
      where rp.room_id = p_room_id
        and rp.user_id <> (s.state->>'current_drawer_id')::uuid
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
        and not exists (
          select 1
          from public.drawing_guesses g
          where g.room_id = p_room_id
            and g.turn_number = p_expected_turn_number
            and g.user_id = rp.user_id
            and g.is_correct
        )
    )
  then
    raise exception 'turn_not_finished';
  end if;

  ids := array(select jsonb_array_elements_text(s.state->'player_order'));
  next_turn := p_expected_turn_number + 1;

  if next_turn > (s.state->>'max_turns')::integer then
    update public.game_sessions
    set state = state || jsonb_build_object(
      'phase', 'finished',
      'turn_ends_at', now()
    ), updated_at = now()
    where room_id = p_room_id;

    update public.rooms set status = 'finished' where id = p_room_id;
    return;
  end if;

  next_id := ids[next_turn]::uuid;

  select * into next_word
  from public.drawing_word_bank w
  where not exists (
    select 1
    from public.drawing_private_words p
    where p.room_id = p_room_id and p.word_id = w.id
  )
  order by random()
  limit 1;

  if next_word.id is null then
    select * into next_word
    from public.drawing_word_bank
    order by random()
    limit 1;
  end if;

  insert into public.drawing_private_words(room_id, turn_number, user_id, word_id)
  values (p_room_id, next_turn, next_id, next_word.id);

  update public.game_sessions
  set state = state || jsonb_build_object(
    'turn_index', next_turn - 1,
    'current_drawer_id', next_id,
    'turn_number', next_turn,
    'turn_started_at', now(),
    'turn_ends_at', now() + interval '60 seconds',
    'guessed_user_ids', '[]'::jsonb
  ), current_round = next_turn, updated_at = now()
  where room_id = p_room_id;
end;
$$;

revoke all on function public.finish_pictionary_turn(uuid, integer) from public, anon;
grant execute on function public.finish_pictionary_turn(uuid, integer) to authenticated;
