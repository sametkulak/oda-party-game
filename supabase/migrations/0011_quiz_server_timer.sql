-- Server-side Hızlı Quiz progression and protection against early/double advances.
-- The same Supabase Cron extension installed by migration 0010 is reused.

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
  v_asked jsonb;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;

  select * into v_session from public.game_sessions
  where room_id = p_room_id and game_key = 'quick_quiz' for update;
  if not found then raise exception 'quiz_session_not_found'; end if;

  v_started_at := (v_session.state->>'question_started_at')::timestamptz;
  v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
  if now() < v_started_at + make_interval(secs => v_duration) then
    raise exception 'question_not_expired';
  end if;

  v_number := coalesce((v_session.state->>'question_number')::integer, 1);
  v_total := coalesce((v_session.state->>'total_questions')::integer, 10);
  if v_number >= v_total then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions
    set state = state || jsonb_build_object('phase', 'finished'), updated_at = now()
    where room_id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;

  v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
  select q.id into v_question_id
  from public.quiz_questions q
  where not (v_asked @> jsonb_build_array(q.id::text))
  order by random()
  limit 1;

  if v_question_id is null then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions
    set state = state || jsonb_build_object('phase', 'finished'), updated_at = now()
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
        'question_started_at', now(),
        'asked_ids', v_asked
      ),
      updated_at = now()
  where room_id = p_room_id;

  return jsonb_build_object('finished', false, 'question_number', v_number + 1);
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
  v_asked jsonb;
  v_processed integer := 0;
begin
  -- Lock room before session, matching the manual host RPC lock order.
  for v_room_id in
    select gs.room_id
    from public.game_sessions gs
    join public.rooms r on r.id = gs.room_id
    where gs.game_key = 'quick_quiz'
      and r.status = 'playing'
      and gs.state->>'question_started_at' is not null
      and now() >=
        (gs.state->>'question_started_at')::timestamptz
        + make_interval(secs => coalesce((gs.state->>'duration_seconds')::integer, 15))
    order by (gs.state->>'question_started_at')::timestamptz
    limit 100
  loop
    select * into v_room
    from public.rooms
    where id = v_room_id
    for update skip locked;

    if not found then
      continue;
    end if;

    select * into v_session
    from public.game_sessions
    where room_id = v_room_id and game_key = 'quick_quiz'
    for update;

    if not found then
      continue;
    end if;

    v_started_at := (v_session.state->>'question_started_at')::timestamptz;
    v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
    if now() < v_started_at + make_interval(secs => v_duration)
       or v_room.status <> 'playing' then
      continue;
    end if;

    v_number := coalesce((v_session.state->>'question_number')::integer, 1);
    v_total := coalesce((v_session.state->>'total_questions')::integer, 10);

    if v_number >= v_total then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions
      set state = state || jsonb_build_object('phase', 'finished'), updated_at = now()
      where room_id = v_room_id;
      v_processed := v_processed + 1;
      continue;
    end if;

    v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
    select q.id into v_question_id
    from public.quiz_questions q
    where not (v_asked @> jsonb_build_array(q.id::text))
    order by random()
    limit 1;

    if v_question_id is null then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions
      set state = state || jsonb_build_object('phase', 'finished'), updated_at = now()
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
          'question_started_at', now(),
          'asked_ids', v_asked
        ),
        updated_at = now()
    where room_id = v_room_id;

    v_processed := v_processed + 1;
  end loop;

  return v_processed;
end;
$$;

revoke all on function public.advance_expired_quiz_questions() from public, anon, authenticated;

select cron.schedule(
  'oda-quick-quiz-question-advance',
  '10 seconds',
  $job$select public.advance_expired_quiz_questions();$job$
);
