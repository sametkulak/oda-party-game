-- SAKU reliability and gameplay options:
-- * accept Tombala in room creation RPCs
-- * persist the number of Pictionary rounds per player
-- * rotate drawers across repeated Pictionary rounds
-- * advance Quick Quiz two seconds after the last active player answers

alter table public.rooms
  add column if not exists pictionary_rounds smallint not null default 1;

alter table public.rooms
  drop constraint if exists rooms_pictionary_rounds_check;

alter table public.rooms
  add constraint rooms_pictionary_rounds_check
  check (pictionary_rounds between 1 and 5);

create or replace function public.create_room_with_options(
  p_code text,
  p_game_key text,
  p_max_players integer,
  p_display_name text,
  p_pictionary_rounds integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room_id uuid;
  v_rounds integer := coalesce(p_pictionary_rounds, 1);
begin
  if v_user_id is null then
    raise exception 'authentication_required';
  end if;

  if p_code !~ '^[A-Z0-9]{6}$' then
    raise exception 'invalid_room_code';
  end if;

  if p_game_key not in ('quick_quiz', 'undercover', 'charades', 'pictionary', 'arena', 'tombala') then
    raise exception 'invalid_game';
  end if;

  if p_max_players < 2 or p_max_players > 20 then
    raise exception 'invalid_player_limit';
  end if;

  if p_game_key in ('pictionary', 'arena') and p_max_players > 8 then
    raise exception 'game_max_eight_players';
  end if;

  if p_game_key = 'pictionary' and (v_rounds < 1 or v_rounds > 5) then
    raise exception 'invalid_pictionary_rounds';
  end if;

  if p_game_key <> 'pictionary' then
    v_rounds := 1;
  end if;

  if char_length(trim(p_display_name)) < 1 or char_length(trim(p_display_name)) > 16 then
    raise exception 'invalid_display_name';
  end if;

  insert into public.rooms (code, host_id, game_key, max_players, pictionary_rounds)
  values (p_code, v_user_id, p_game_key, p_max_players, v_rounds)
  returning id into v_room_id;

  insert into public.room_players (room_id, user_id, display_name, is_host)
  values (v_room_id, v_user_id, trim(p_display_name), true);

  return v_room_id;
end;
$$;

-- Keep the original RPC available to older clients, with one round by default.
create or replace function public.create_room(
  p_code text,
  p_game_key text,
  p_max_players integer,
  p_display_name text
)
returns uuid
language sql
security definer
set search_path = ''
as $$
  select public.create_room_with_options(
    p_code, p_game_key, p_max_players, p_display_name, 1
  );
$$;

revoke all on function public.create_room_with_options(text, text, integer, text, integer) from public, anon;
revoke all on function public.create_room(text, text, integer, text) from public, anon;
grant execute on function public.create_room_with_options(text, text, integer, text, integer) to authenticated;
grant execute on function public.create_room(text, text, integer, text) to authenticated;

create or replace function public.start_pictionary_game(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_ids uuid[];
  v_count integer;
  v_rounds integer;
  v_word public.drawing_word_bank%rowtype;
  v_first uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  select * into v_room
  from public.rooms
  where id = p_room_id
  for update;

  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> auth.uid() then raise exception 'host_only'; end if;
  if v_room.game_key <> 'pictionary' then raise exception 'wrong_game'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;

  select array_agg(user_id order by joined_at), count(*)
    into v_ids, v_count
  from public.room_players
  where room_id = p_room_id;

  if v_count < 2 then raise exception 'need_two_players'; end if;
  if v_count > 8 or v_room.max_players > 8 then raise exception 'pictionary_max_eight_players'; end if;

  v_rounds := greatest(1, least(coalesce(v_room.pictionary_rounds, 1)::integer, 5));

  select * into v_word
  from public.drawing_word_bank
  order by random()
  limit 1;

  if v_word.id is null then raise exception 'drawing_word_bank_empty'; end if;
  v_first := v_ids[1];

  delete from public.drawing_private_words where room_id = p_room_id;
  delete from public.drawing_scores where room_id = p_room_id;
  delete from public.drawing_guesses where room_id = p_room_id;
  delete from public.drawing_strokes where room_id = p_room_id;

  insert into public.drawing_scores(room_id, user_id, score)
  select p_room_id, player_id, 0
  from unnest(v_ids) as player_id;

  insert into public.drawing_private_words(room_id, turn_number, user_id, word_id)
  values (p_room_id, 1, v_first, v_word.id);

  insert into public.game_sessions(room_id, game_key, state, current_round, started_at)
  values (
    p_room_id,
    'pictionary',
    jsonb_build_object(
      'phase', 'playing',
      'player_order', to_jsonb(v_ids),
      'turn_index', 0,
      'current_drawer_id', v_first,
      'turn_number', 1,
      'max_turns', v_count * v_rounds,
      'rounds_per_player', v_rounds,
      'turn_seconds', 60,
      'turn_started_at', clock_timestamp(),
      'turn_ends_at', clock_timestamp() + interval '60 seconds',
      'guessed_user_ids', '[]'::jsonb
    ),
    1,
    clock_timestamp()
  )
  on conflict (room_id) do update
    set game_key = 'pictionary',
        state = excluded.state,
        current_round = 1,
        started_at = excluded.started_at,
        updated_at = clock_timestamp();

  update public.rooms set status = 'playing' where id = p_room_id;
end;
$$;

revoke all on function public.start_pictionary_game(uuid) from public, anon;
grant execute on function public.start_pictionary_game(uuid) to authenticated;

create or replace function public.finish_pictionary_turn(
  p_room_id uuid,
  p_expected_turn_number integer
)
returns void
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

  if not found then raise exception 'pictionary_session_not_found'; end if;
  if s.state->>'phase' <> 'playing' then return; end if;

  -- Late finish calls from another client must not advance a newer turn.
  if (s.state->>'turn_number')::integer <> p_expected_turn_number then
    return;
  end if;

  if clock_timestamp() < (s.state->>'turn_ends_at')::timestamptz
    and not exists (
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

  if cardinality(ids) is null or cardinality(ids) = 0 then
    raise exception 'pictionary_player_order_empty';
  end if;

  if next_turn > (s.state->>'max_turns')::integer then
    update public.game_sessions
    set state = state || jsonb_build_object('phase', 'finished', 'turn_ends_at', clock_timestamp()),
        updated_at = clock_timestamp()
    where room_id = p_room_id;

    update public.rooms set status = 'finished' where id = p_room_id;
    return;
  end if;

  -- Repeat the player order for each configured round.
  next_id := ids[((next_turn - 1) % cardinality(ids)) + 1]::uuid;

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
    'turn_started_at', clock_timestamp(),
    'turn_ends_at', clock_timestamp() + interval '60 seconds',
    'guessed_user_ids', '[]'::jsonb
  ), current_round = next_turn, updated_at = clock_timestamp()
  where room_id = p_room_id;
end;
$$;

revoke all on function public.finish_pictionary_turn(uuid, integer) from public, anon;
grant execute on function public.finish_pictionary_turn(uuid, integer) to authenticated;

create or replace function public.advance_expired_pictionary_turns()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions%rowtype;
  v_ids text[];
  v_next integer;
  v_next_word public.drawing_word_bank%rowtype;
  v_next_id uuid;
  v_now timestamptz;
  v_processed integer := 0;
begin
  for v_session in
    select gs.*
    from public.game_sessions gs
    where gs.game_key = 'pictionary'
      and gs.state->>'phase' = 'playing'
      and (gs.state->>'turn_ends_at')::timestamptz <= clock_timestamp()
    order by (gs.state->>'turn_ends_at')::timestamptz
    limit 100
    for update of gs skip locked
  loop
    v_now := clock_timestamp();
    v_ids := array(select jsonb_array_elements_text(v_session.state->'player_order'));
    v_next := (v_session.state->>'turn_number')::integer + 1;

    if v_next > (v_session.state->>'max_turns')::integer then
      update public.game_sessions
      set state = state || jsonb_build_object('phase', 'finished', 'turn_ends_at', v_now),
          updated_at = v_now
      where room_id = v_session.room_id;

      update public.rooms set status = 'finished' where id = v_session.room_id;
    else
      if cardinality(v_ids) is null or cardinality(v_ids) = 0 then
        continue;
      end if;

      v_next_id := v_ids[((v_next - 1) % cardinality(v_ids)) + 1]::uuid;

      select * into v_next_word
      from public.drawing_word_bank w
      where not exists (
        select 1 from public.drawing_private_words p
        where p.room_id = v_session.room_id and p.word_id = w.id
      )
      order by random()
      limit 1;

      if v_next_word.id is null then
        select * into v_next_word from public.drawing_word_bank order by random() limit 1;
      end if;

      insert into public.drawing_private_words(room_id, turn_number, user_id, word_id)
      values (v_session.room_id, v_next, v_next_id, v_next_word.id);

      update public.game_sessions
      set state = state || jsonb_build_object(
        'turn_index', v_next - 1,
        'current_drawer_id', v_next_id,
        'turn_number', v_next,
        'turn_started_at', v_now,
        'turn_ends_at', v_now + interval '60 seconds',
        'guessed_user_ids', '[]'::jsonb
      ), current_round = v_next, updated_at = v_now
      where room_id = v_session.room_id;
    end if;

    v_processed := v_processed + 1;
  end loop;
  return v_processed;
end;
$$;

-- Make the current RPC reject invalid early manual advances but allow a fully
-- answered question to move after the shared two-second grace period.
create or replace function public.advance_quiz_question(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_question_id uuid;
  v_number integer;
  v_total integer;
  v_duration integer;
  v_started_at timestamptz;
  v_all_answered_at timestamptz;
  v_now timestamptz;
  v_asked jsonb;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;

  select * into v_session
  from public.game_sessions
  where room_id = p_room_id and game_key = 'quick_quiz'
  for update;

  if not found then raise exception 'quiz_session_not_found'; end if;

  v_now := clock_timestamp();
  v_started_at := (v_session.state->>'question_started_at')::timestamptz;
  v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
  v_all_answered_at := nullif(v_session.state->>'all_answered_at', '')::timestamptz;

  if v_now < v_started_at + make_interval(secs => v_duration)
    and (v_all_answered_at is null or v_now < v_all_answered_at + interval '2 seconds') then
    raise exception 'question_not_ready';
  end if;

  v_number := coalesce((v_session.state->>'question_number')::integer, 1);
  v_total := coalesce((v_session.state->>'total_questions')::integer, 10);

  if v_number >= v_total then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions
    set state = state || jsonb_build_object('phase', 'finished'),
        updated_at = v_now
    where room_id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;

  v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
  select q.id into v_question_id
  from public.quiz_questions q
  where q.is_active = true
    and not (v_asked @> jsonb_build_array(q.id::text))
  order by random()
  limit 1;

  if v_question_id is null then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions
    set state = state || jsonb_build_object('phase', 'finished'),
        updated_at = v_now
    where room_id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;

  v_asked := v_asked || jsonb_build_array(v_question_id::text);

  update public.game_sessions
  set current_round = v_number + 1,
      state = jsonb_build_object(
        'question_id', v_question_id,
        'question_number', v_number + 1,
        'total_questions', v_total,
        'duration_seconds', v_duration,
        'question_started_at', v_now,
        'asked_ids', v_asked
      ),
      updated_at = v_now
  where room_id = p_room_id;

  return jsonb_build_object('finished', false, 'question_number', v_number + 1);
end;
$$;

create or replace function public.get_current_quiz_question(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions%rowtype;
  v_question public.quiz_questions%rowtype;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_session
  from public.game_sessions
  where room_id = p_room_id and game_key = 'quick_quiz';

  if not found then raise exception 'quiz_session_not_found'; end if;

  select * into v_question
  from public.quiz_questions
  where id = (v_session.state->>'question_id')::uuid;

  if not found then raise exception 'quiz_question_not_found'; end if;

  return jsonb_build_object(
    'question_id', v_question.id,
    'category', v_question.category,
    'question', v_question.question,
    'options', v_question.options,
    'question_number', coalesce((v_session.state->>'question_number')::integer, 1),
    'total_questions', coalesce((v_session.state->>'total_questions')::integer, 10),
    'question_started_at', v_session.state->>'question_started_at',
    'duration_seconds', coalesce((v_session.state->>'duration_seconds')::integer, 15),
    'all_answered_at', v_session.state->>'all_answered_at',
    'server_now', clock_timestamp()
  );
end;
$$;

create or replace function public.submit_quiz_answer(p_room_id uuid, p_selected_index integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_session public.game_sessions%rowtype;
  v_question public.quiz_questions%rowtype;
  v_started_at timestamptz;
  v_answered_at timestamptz;
  v_elapsed numeric;
  v_points integer := 0;
  v_total integer := 0;
  v_correct boolean;
  v_active_players integer := 0;
  v_answered_players integer := 0;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;
  if p_selected_index < 0 or p_selected_index > 3 then
    raise exception 'invalid_answer';
  end if;

  select * into v_session
  from public.game_sessions
  where room_id = p_room_id and game_key = 'quick_quiz'
  for update;

  if not found then raise exception 'quiz_session_not_found'; end if;
  if (select status from public.rooms where id = p_room_id) <> 'playing' then
    raise exception 'game_not_active';
  end if;

  select * into v_question
  from public.quiz_questions
  where id = (v_session.state->>'question_id')::uuid;

  if not found then raise exception 'quiz_question_not_found'; end if;

  v_answered_at := clock_timestamp();
  v_started_at := (v_session.state->>'question_started_at')::timestamptz;

  if v_answered_at > v_started_at
      + make_interval(secs => coalesce((v_session.state->>'duration_seconds')::integer, 15)) then
    raise exception 'answer_time_expired';
  end if;

  v_correct := p_selected_index = v_question.correct_index;
  if v_correct then
    v_elapsed := greatest(0, extract(epoch from (v_answered_at - v_started_at)));
    v_points := 100 + greatest(0, 50 - floor(v_elapsed * 3)::integer);
  end if;

  insert into public.quiz_answers
    (room_id, user_id, question_id, selected_index, is_correct, points_awarded)
  values
    (p_room_id, v_user_id, v_question.id, p_selected_index, v_correct, v_points)
  on conflict (room_id, user_id, question_id) do nothing;

  if not found then raise exception 'already_answered'; end if;

  if v_points > 0 then
    insert into public.quiz_scores as current_score (room_id, user_id, score)
    values (p_room_id, v_user_id, v_points)
    on conflict (room_id, user_id) do update
      set score = current_score.score + excluded.score,
          updated_at = clock_timestamp();
  else
    insert into public.quiz_scores (room_id, user_id, score)
    values (p_room_id, v_user_id, 0)
    on conflict (room_id, user_id) do nothing;
  end if;

  select score into v_total
  from public.quiz_scores
  where room_id = p_room_id and user_id = v_user_id;

  -- Only currently connected players participate in the early transition.
  select count(*) into v_active_players
  from public.room_players rp
  where rp.room_id = p_room_id
    and rp.is_connected
    and rp.last_seen_at >= v_answered_at - interval '60 seconds';

  select count(*) into v_answered_players
  from public.quiz_answers qa
  join public.room_players rp
    on rp.room_id = qa.room_id and rp.user_id = qa.user_id
  where qa.room_id = p_room_id
    and qa.question_id = v_question.id
    and rp.is_connected
    and rp.last_seen_at >= v_answered_at - interval '60 seconds';

  if v_active_players > 0 and v_answered_players >= v_active_players
    and not (v_session.state ? 'all_answered_at') then
    update public.game_sessions
    set state = state || jsonb_build_object('all_answered_at', v_answered_at),
        updated_at = v_answered_at
    where room_id = p_room_id
      and game_key = 'quick_quiz'
      and state->>'question_id' = v_question.id::text;
  end if;

  return jsonb_build_object(
    'correct', v_correct,
    'correct_index', v_question.correct_index,
    'points_awarded', v_points,
    'total_score', coalesce(v_total, 0),
    'answered_at', v_answered_at,
    'explanation', v_question.explanation
  );
end;
$$;

create or replace function public.advance_expired_quiz_questions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room_id uuid;
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_question_id uuid;
  v_number integer;
  v_total integer;
  v_duration integer;
  v_started_at timestamptz;
  v_all_answered_at timestamptz;
  v_asked jsonb;
  v_now timestamptz;
  v_processed integer := 0;
begin
  for v_room_id in
    select r.id
    from public.rooms r
    join public.game_sessions gs on gs.room_id = r.id
    where gs.game_key = 'quick_quiz'
      and r.status = 'playing'
      and gs.state->>'question_started_at' is not null
      and (
        clock_timestamp() >= (gs.state->>'question_started_at')::timestamptz
          + make_interval(secs => coalesce((gs.state->>'duration_seconds')::integer, 15))
        or (
          nullif(gs.state->>'all_answered_at', '') is not null
          and clock_timestamp() >= (gs.state->>'all_answered_at')::timestamptz + interval '2 seconds'
        )
      )
    order by (gs.state->>'question_started_at')::timestamptz
    limit 100
  loop
    select * into v_room
    from public.rooms
    where id = v_room_id
    for update skip locked;

    if not found then continue; end if;

    select * into v_session
    from public.game_sessions
    where room_id = v_room_id and game_key = 'quick_quiz'
    for update;

    if not found then continue; end if;

    v_now := clock_timestamp();
    v_started_at := (v_session.state->>'question_started_at')::timestamptz;
    v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
    v_all_answered_at := nullif(v_session.state->>'all_answered_at', '')::timestamptz;

    if v_room.status <> 'playing'
      or (
        v_now < v_started_at + make_interval(secs => v_duration)
        and (v_all_answered_at is null or v_now < v_all_answered_at + interval '2 seconds')
      ) then
      continue;
    end if;

    v_number := coalesce((v_session.state->>'question_number')::integer, 1);
    v_total := coalesce((v_session.state->>'total_questions')::integer, 10);

    if v_number >= v_total then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions
      set state = state || jsonb_build_object('phase', 'finished'),
          updated_at = v_now
      where room_id = v_room_id;
      v_processed := v_processed + 1;
      continue;
    end if;

    v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
    select q.id into v_question_id
    from public.quiz_questions q
    where q.is_active = true
      and not (v_asked @> jsonb_build_array(q.id::text))
    order by random()
    limit 1;

    if v_question_id is null then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions
      set state = state || jsonb_build_object('phase', 'finished'),
          updated_at = v_now
      where room_id = v_room_id;
      v_processed := v_processed + 1;
      continue;
    end if;

    v_asked := v_asked || jsonb_build_array(v_question_id::text);

    update public.game_sessions
    set current_round = v_number + 1,
        state = jsonb_build_object(
          'question_id', v_question_id,
          'question_number', v_number + 1,
          'total_questions', v_total,
          'duration_seconds', v_duration,
          'question_started_at', v_now,
          'asked_ids', v_asked
        ),
        updated_at = v_now
    where room_id = v_room_id;

    v_processed := v_processed + 1;
  end loop;

  return v_processed;
end;
$$;

do $$
declare
  v_job record;
begin
  for v_job in
    select jobid
    from cron.job
    where jobname = 'oda-quick-quiz-question-advance'
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;

  perform cron.schedule(
    'oda-quick-quiz-question-advance',
    '1 second',
    $job$select public.advance_expired_quiz_questions();$job$
  );
exception
  when others then
    raise warning 'Quick Quiz cron schedule was not changed: %', sqlerrm;
end;
$$;
