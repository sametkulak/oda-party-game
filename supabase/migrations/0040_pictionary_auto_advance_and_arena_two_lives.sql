-- Pictionary: advance the turn on the server when every connected guesser is correct.
-- Arena: two lives per player.

alter table public.arena_players
  drop constraint if exists arena_players_lives_check;

-- Historical and active rows must satisfy the tightened two-life constraint.
update public.arena_players
set lives = least(lives, 2)
where lives > 2;

alter table public.arena_players
  alter column lives set default 2;

alter table public.arena_players
  add constraint arena_players_lives_check
  check (lives between 0 and 2);

create or replace function public.submit_pictionary_guess(p_room_id uuid, p_guess text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.game_sessions%rowtype;
  v_word text;
  v_guess_norm text;
  v_word_norm text;
  v_elapsed integer;
  v_points integer;
  v_all_guessed boolean;
  v_turn_number integer;
  v_player_order text[];
  v_next_turn integer;
  v_next_drawer uuid;
  v_next_word public.drawing_word_bank%rowtype;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  if char_length(trim(coalesce(p_guess,''))) < 1 or char_length(p_guess) > 80 then
    raise exception 'invalid_guess';
  end if;

  select * into s
  from public.game_sessions
  where room_id = p_room_id and game_key = 'pictionary'
  for update;

  if not found or s.state->>'phase' <> 'playing' then
    raise exception 'game_not_playing';
  end if;

  v_turn_number := (s.state->>'turn_number')::integer;

  if s.state->>'current_drawer_id' = auth.uid()::text then
    raise exception 'drawer_cannot_guess';
  end if;

  if clock_timestamp() > (s.state->>'turn_ends_at')::timestamptz then
    raise exception 'turn_expired';
  end if;

  if exists (
    select 1 from public.drawing_guesses
    where room_id = p_room_id
      and turn_number = v_turn_number
      and user_id = auth.uid()
      and is_correct
  ) then
    raise exception 'already_guessed';
  end if;

  if exists (
    select 1 from public.drawing_guesses
    where room_id = p_room_id
      and turn_number = v_turn_number
      and user_id = auth.uid()
      and created_at > clock_timestamp() - interval '1 second'
  ) then
    raise exception 'guess_rate_limited';
  end if;

  select w.word into v_word
  from public.drawing_private_words p
  join public.drawing_word_bank w on w.id = p.word_id
  where p.room_id = p_room_id and p.turn_number = v_turn_number;

  if v_word is null then
    raise exception 'pictionary_secret_word_missing';
  end if;

  v_guess_norm := regexp_replace(
    translate(lower(trim(p_guess)), 'İIıŞşĞğÜüÖöÇç', 'iiissgguuoocc'),
    '[^a-z0-9]', '', 'g'
  );
  v_word_norm := regexp_replace(
    translate(lower(trim(v_word)), 'İIıŞşĞğÜüÖöÇç', 'iiissgguuoocc'),
    '[^a-z0-9]', '', 'g'
  );

  if v_guess_norm <> v_word_norm then
    insert into public.drawing_guesses
      (room_id, turn_number, user_id, guess, is_correct, points_awarded)
    values
      (p_room_id, v_turn_number, auth.uid(), trim(p_guess), false, 0);

    return jsonb_build_object('correct', false, 'points', 0, 'all_guessed', false);
  end if;

  v_elapsed := greatest(
    0,
    floor(extract(epoch from (
      clock_timestamp() - (s.state->>'turn_started_at')::timestamptz
    )))::integer
  );

  v_points := case
    when v_elapsed <= 10 then 15
    when v_elapsed <= 20 then 13
    when v_elapsed <= 30 then 11
    when v_elapsed <= 40 then 9
    when v_elapsed <= 50 then 7
    else 5
  end;

  insert into public.drawing_guesses
    (room_id, turn_number, user_id, guess, is_correct, points_awarded)
  values
    (p_room_id, v_turn_number, auth.uid(), trim(p_guess), true, v_points);

  update public.drawing_scores
  set score = score + v_points,
      correct_guesses = correct_guesses + 1
  where room_id = p_room_id and user_id = auth.uid();

  update public.drawing_scores
  set score = score + 5
  where room_id = p_room_id
    and user_id = (s.state->>'current_drawer_id')::uuid;

  update public.game_sessions
  set state = jsonb_set(
        state,
        '{guessed_user_ids}',
        coalesce(state->'guessed_user_ids', '[]'::jsonb) || jsonb_build_array(auth.uid()::text),
        true
      ),
      updated_at = clock_timestamp()
  where room_id = p_room_id;

  select not exists (
    select 1
    from public.room_players rp
    where rp.room_id = p_room_id
      and rp.user_id <> (s.state->>'current_drawer_id')::uuid
      and rp.is_connected
      and rp.last_seen_at >= clock_timestamp() - interval '60 seconds'
      and not exists (
        select 1
        from public.drawing_guesses g
        where g.room_id = p_room_id
          and g.turn_number = v_turn_number
          and g.user_id = rp.user_id
          and g.is_correct
      )
  ) into v_all_guessed;

  -- Advance the shared turn in this same transaction as the final correct
  -- answer. This avoids a second client RPC and any finish-check race.
  if v_all_guessed then
    v_player_order := array(
      select jsonb_array_elements_text(s.state->'player_order')
    );
    v_next_turn := v_turn_number + 1;

    if cardinality(v_player_order) is null or cardinality(v_player_order) = 0 then
      raise exception 'pictionary_player_order_empty';
    end if;

    if v_next_turn > (s.state->>'max_turns')::integer then
      update public.game_sessions
      set state = state || jsonb_build_object(
            'phase', 'finished',
            'turn_ends_at', clock_timestamp()
          ),
          updated_at = clock_timestamp()
      where room_id = p_room_id;

      update public.rooms set status = 'finished' where id = p_room_id;
    else
      v_next_drawer := v_player_order[
        ((v_next_turn - 1) % cardinality(v_player_order)) + 1
      ]::uuid;

      select * into v_next_word
      from public.drawing_word_bank w
      where not exists (
        select 1
        from public.drawing_private_words p
        where p.room_id = p_room_id and p.word_id = w.id
      )
      order by random()
      limit 1;

      if v_next_word.id is null then
        select * into v_next_word
        from public.drawing_word_bank
        order by random()
        limit 1;
      end if;

      insert into public.drawing_private_words(room_id, turn_number, user_id, word_id)
      values (p_room_id, v_next_turn, v_next_drawer, v_next_word.id);

      update public.game_sessions
      set state = state || jsonb_build_object(
            'turn_index', v_next_turn - 1,
            'current_drawer_id', v_next_drawer,
            'turn_number', v_next_turn,
            'turn_started_at', clock_timestamp(),
            'turn_ends_at', clock_timestamp() + interval '60 seconds',
            'guessed_user_ids', '[]'::jsonb
          ),
          current_round = v_next_turn,
          updated_at = clock_timestamp()
      where room_id = p_room_id;
    end if;
  end if;

  return jsonb_build_object(
    'correct', true,
    'points', v_points,
    'drawer_points', 5,
    'all_guessed', v_all_guessed,
    'turn_advanced', v_all_guessed
  );
end;
$$;

revoke all on function public.submit_pictionary_guess(uuid, text) from public, anon;
grant execute on function public.submit_pictionary_guess(uuid, text) to authenticated;
