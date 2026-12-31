-- Pictionary: advance the turn on the server when every connected guesser is correct.
-- Arena: two lives per player.

alter table public.arena_players
  alter column lives set default 2;

alter table public.arena_players
  drop constraint if exists arena_players_lives_check;

alter table public.arena_players
  add constraint arena_players_lives_check
  check (lives between 0 and 2);

-- Apply the new maximum to any arena sessions that were still active at deploy time.
update public.arena_players ap
set lives = least(ap.lives, 2)
from public.rooms r
where r.id = ap.room_id
  and r.game_key = 'arena'
  and r.status in ('waiting', 'playing')
  and ap.lives > 2;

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

  -- One authoritative server-side turn transition. Concurrent late requests
  -- are harmless because finish_pictionary_turn checks the expected turn number.
  if v_all_guessed then
    perform public.finish_pictionary_turn(p_room_id, v_turn_number);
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
