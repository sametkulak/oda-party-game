-- Keep Quick Quiz progression server-authoritative and tightly synchronized.
-- The cron worker advances the shared game_sessions row once per second.
-- Every client receives that same row through Supabase Realtime.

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

  if not found then
    raise exception 'quiz_session_not_found';
  end if;

  select * into v_question
  from public.quiz_questions
  where id = (v_session.state ->> 'question_id')::uuid;

  if not found then
    raise exception 'quiz_question_not_found';
  end if;

  return jsonb_build_object(
    'question_id', v_question.id,
    'category', v_question.category,
    'question', v_question.question,
    'options', v_question.options,
    'question_number', coalesce((v_session.state ->> 'question_number')::integer, 1),
    'total_questions', coalesce((v_session.state ->> 'total_questions')::integer, 10),
    'question_started_at', v_session.state ->> 'question_started_at',
    'duration_seconds', coalesce((v_session.state ->> 'duration_seconds')::integer, 15),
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

  if not found then
    raise exception 'quiz_session_not_found';
  end if;

  if (select status from public.rooms where id = p_room_id) <> 'playing' then
    raise exception 'game_not_active';
  end if;

  select * into v_question
  from public.quiz_questions
  where id = (v_session.state ->> 'question_id')::uuid;

  if not found then
    raise exception 'quiz_question_not_found';
  end if;

  -- Use the actual database clock after acquiring the shared session lock.
  -- now() is the transaction-start timestamp and can be stale after lock waits.
  v_answered_at := clock_timestamp();
  v_started_at := (v_session.state ->> 'question_started_at')::timestamptz;

  if v_answered_at > v_started_at
      + make_interval(secs => coalesce((v_session.state ->> 'duration_seconds')::integer, 15)) then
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

  if not found then
    raise exception 'already_answered';
  end if;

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

-- Replace the existing 10-second worker. A single database update advances
-- the shared question; all players receive it through the game_sessions channel.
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
end;
$$;
