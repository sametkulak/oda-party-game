-- ODA database setup: migrations 0001 through 0027
-- Run this file once in the Supabase SQL Editor for a new ODA project.
-- Keep the original migration files as the source of truth.



-- ============================================================================
-- supabase/migrations/0001_initial_schema.sql
-- ============================================================================

-- ODA initial schema
-- Requires Supabase Auth anonymous sign-in to be enabled.
create extension if not exists pgcrypto;

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z0-9]{6}$'),
  host_id uuid not null references auth.users(id) on delete cascade,
  game_key text not null check (game_key in ('quick_quiz', 'undercover', 'charades')),
  max_players smallint not null check (max_players between 2 and 20),
  status text not null default 'waiting' check (status in ('waiting', 'playing', 'finished')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '3 hours')
);

create table if not exists public.room_players (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 16),
  is_host boolean not null default false,
  is_ready boolean not null default false,
  joined_at timestamptz not null default now(),
  unique (room_id, user_id)
);

create table if not exists public.game_sessions (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null unique references public.rooms(id) on delete cascade,
  game_key text not null check (game_key in ('quick_quiz', 'undercover', 'charades')),
  state jsonb not null default '{}'::jsonb,
  current_round integer not null default 0,
  started_at timestamptz,
  updated_at timestamptz not null default now()
);

create index if not exists idx_rooms_code_status on public.rooms(code, status);
create index if not exists idx_room_players_room on public.room_players(room_id);
create index if not exists idx_room_players_user on public.room_players(user_id);

alter table public.rooms enable row level security;
alter table public.room_players enable row level security;
alter table public.game_sessions enable row level security;

-- Room members can see their room and its player list.
create policy "room members can read rooms"
on public.rooms for select to authenticated
using (
  exists (
    select 1 from public.room_players rp
    where rp.room_id = rooms.id and rp.user_id = (select auth.uid())
  )
);

create policy "room members can read players"
on public.room_players for select to authenticated
using (
  exists (
    select 1 from public.room_players mine
    where mine.room_id = room_players.room_id and mine.user_id = (select auth.uid())
  )
);

create policy "room members can read game sessions"
on public.game_sessions for select to authenticated
using (
  exists (
    select 1 from public.room_players rp
    where rp.room_id = game_sessions.room_id and rp.user_id = (select auth.uid())
  )
);

-- All writes go through validated RPC functions. Do not add broad client write policies.

create or replace function public.create_room(
  p_code text,
  p_game_key text,
  p_max_players integer,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required';
  end if;
  if p_code !~ '^[A-Z0-9]{6}$' then
    raise exception 'invalid_room_code';
  end if;
  if p_game_key not in ('quick_quiz', 'undercover', 'charades') then
    raise exception 'invalid_game';
  end if;
  if p_max_players < 2 or p_max_players > 20 then
    raise exception 'invalid_player_limit';
  end if;
  if char_length(trim(p_display_name)) < 1 or char_length(trim(p_display_name)) > 16 then
    raise exception 'invalid_display_name';
  end if;

  insert into public.rooms (code, host_id, game_key, max_players)
  values (p_code, v_user_id, p_game_key, p_max_players)
  returning id into v_room_id;

  insert into public.room_players (room_id, user_id, display_name, is_host)
  values (v_room_id, v_user_id, trim(p_display_name), true);

  return v_room_id;
end;
$$;

create or replace function public.join_room(
  p_code text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_existing_room_id uuid;
  v_count integer;
begin
  if v_user_id is null then
    raise exception 'authentication_required';
  end if;
  if char_length(trim(p_display_name)) < 1 or char_length(trim(p_display_name)) > 16 then
    raise exception 'invalid_display_name';
  end if;

  select rp.room_id into v_existing_room_id
  from public.room_players rp
  join public.rooms r on r.id = rp.room_id
  where rp.user_id = v_user_id and r.code = upper(p_code) and r.status = 'waiting'
  limit 1;

  if v_existing_room_id is not null then
    return v_existing_room_id;
  end if;

  select * into v_room
  from public.rooms
  where code = upper(p_code) and status = 'waiting' and expires_at > now()
  for update;

  if not found then
    raise exception 'room_not_found_or_closed';
  end if;

  select count(*) into v_count
  from public.room_players
  where room_id = v_room.id;

  if v_count >= v_room.max_players then
    raise exception 'room_is_full';
  end if;

  insert into public.room_players (room_id, user_id, display_name)
  values (v_room.id, v_user_id, trim(p_display_name));

  return v_room.id;
end;
$$;

revoke all on function public.create_room(text, text, integer, text) from public;
revoke all on function public.join_room(text, text) from public;
grant execute on function public.create_room(text, text, integer, text) to authenticated;
grant execute on function public.join_room(text, text) to authenticated;

-- Add these tables to Supabase Realtime from the Dashboard:
-- rooms, room_players, game_sessions.



-- ============================================================================
-- supabase/migrations/0002_room_security_and_start.sql
-- ============================================================================

-- ODA multiplayer security and room lifecycle
-- Fixes recursive room_players RLS checks and adds the host-only start RPC.

create or replace function public.is_room_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.room_players rp
    where rp.room_id = p_room_id
      and rp.user_id = (select auth.uid())
  );
$$;

revoke all on function public.is_room_member(uuid) from public;
grant execute on function public.is_room_member(uuid) to authenticated;

drop policy if exists "room members can read rooms" on public.rooms;
drop policy if exists "room members can read players" on public.room_players;
drop policy if exists "room members can read game sessions" on public.game_sessions;

create policy "room members can read rooms"
on public.rooms for select to authenticated
using (public.is_room_member(id));

create policy "room members can read players"
on public.room_players for select to authenticated
using (public.is_room_member(room_id));

create policy "room members can read game sessions"
on public.game_sessions for select to authenticated
using (public.is_room_member(room_id));

create or replace function public.start_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
begin
  if v_user_id is null then
    raise exception 'authentication_required';
  end if;

  select * into v_room
  from public.rooms
  where id = p_room_id
  for update;

  if not found then
    raise exception 'room_not_found';
  end if;

  if v_room.host_id <> v_user_id then
    raise exception 'host_only';
  end if;

  if v_room.status <> 'waiting' then
    raise exception 'room_not_waiting';
  end if;

  if (select count(*) from public.room_players where room_id = p_room_id) < 2 then
    raise exception 'need_two_players';
  end if;

  insert into public.game_sessions (room_id, game_key, state, current_round, started_at)
  values (p_room_id, v_room.game_key, '{}'::jsonb, 1, now())
  on conflict (room_id) do update
    set game_key = excluded.game_key,
        state = excluded.state,
        current_round = excluded.current_round,
        started_at = excluded.started_at,
        updated_at = now();

  update public.rooms set status = 'playing' where id = p_room_id;
end;
$$;

revoke all on function public.start_room(uuid) from public;
grant execute on function public.start_room(uuid) to authenticated;


-- Enable live lobby updates without requiring a manual Dashboard step.
do $$
declare
  v_table text;
begin
  foreach v_table in array array['rooms', 'room_players', 'game_sessions']
  loop
    if not exists (
      select 1
      from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = v_table
    ) then
      execute format('alter publication supabase_realtime add table public.%I', v_table);
    end if;
  end loop;
end;
$$;



-- ============================================================================
-- supabase/migrations/0003_quick_quiz.sql
-- ============================================================================

-- ODA Quick Quiz: server-side question bank, scoring and synchronized rounds.
-- Correct answers stay private in quiz_questions and are never included in game_sessions.state.

create table if not exists public.quiz_questions (
  id uuid primary key default gen_random_uuid(),
  category text not null,
  question text not null unique,
  options jsonb not null check (jsonb_typeof(options) = 'array' and jsonb_array_length(options) = 4),
  correct_index smallint not null check (correct_index between 0 and 3),
  explanation text not null default ''
);

create table if not exists public.quiz_scores (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  score integer not null default 0 check (score >= 0),
  updated_at timestamptz not null default now(),
  primary key (room_id, user_id)
);

create table if not exists public.quiz_answers (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  question_id uuid not null references public.quiz_questions(id),
  selected_index smallint not null check (selected_index between 0 and 3),
  is_correct boolean not null,
  points_awarded integer not null default 0,
  answered_at timestamptz not null default now(),
  unique (room_id, user_id, question_id)
);

alter table public.quiz_questions enable row level security;
alter table public.quiz_scores enable row level security;
alter table public.quiz_answers enable row level security;

drop policy if exists "room members can read quiz scores" on public.quiz_scores;
create policy "room members can read quiz scores"
on public.quiz_scores for select to authenticated
using (public.is_room_member(room_id));

-- No client SELECT policy is created for quiz_questions or quiz_answers.
-- All access to question content and answer validation is through the RPCs below.

insert into public.quiz_questions (category, question, options, correct_index, explanation) values
('Bilim', 'Güneş Sistemi''nin en büyük gezegeni hangisidir?', '["Dünya","Satürn","Jüpiter","Neptün"]'::jsonb, 2, 'Jüpiter, Güneş Sistemi''nin en büyük gezegenidir.'),
('Coğrafya', 'Dünyanın yüzölçümü bakımından en büyük ülkesi hangisidir?', '["Kanada","Rusya","Çin","ABD"]'::jsonb, 1, 'Rusya, yüzölçümü bakımından dünyanın en büyük ülkesidir.'),
('Bilim', 'Suyun kimyasal formülü nedir?', '["CO2","O2","H2O","NaCl"]'::jsonb, 2, 'Bir su molekülü iki hidrojen ve bir oksijen atomundan oluşur.'),
('Tarih', 'Türkiye Cumhuriyeti hangi yılda ilan edilmiştir?', '["1919","1920","1922","1923"]'::jsonb, 3, 'Cumhuriyet 29 Ekim 1923 tarihinde ilan edilmiştir.'),
('Teknoloji', 'HTML temel olarak ne için kullanılır?', '["Veritabanı yönetimi","Web sayfası yapısını tanımlama","İşletim sistemi geliştirme","Görüntü işleme"]'::jsonb, 1, 'HTML, web içeriğinin yapısını tanımlar.'),
('Doğa', 'Fotosentez sırasında bitkiler atmosferden hangi gazı alır?', '["Oksijen","Azot","Karbondioksit","Hidrojen"]'::jsonb, 2, 'Bitkiler fotosentez sırasında karbondioksit kullanır.'),
('Spor', 'Bir basketbol takımında sahada aynı anda kaç oyuncu bulunur?', '["4","5","6","7"]'::jsonb, 1, 'Basketbolda her takım sahada beş oyuncuyla yer alır.'),
('Sanat', 'Mona Lisa tablosunu kim yapmıştır?', '["Vincent van Gogh","Pablo Picasso","Leonardo da Vinci","Claude Monet"]'::jsonb, 2, 'Mona Lisa, Leonardo da Vinci tarafından yapılmıştır.'),
('Bilim', 'Işığın boşluktaki hızı yaklaşık kaç km/s''dir?', '["30.000","150.000","300.000","3.000.000"]'::jsonb, 2, 'Işık boşlukta saniyede yaklaşık 300.000 kilometre yol alır.'),
('Coğrafya', 'Japonya''nın başkenti neresidir?', '["Seul","Pekin","Kyoto","Tokyo"]'::jsonb, 3, 'Japonya''nın başkenti Tokyo''dur.'),
('Teknoloji', 'CPU kısaltmasının açılımı nedir?', '["Central Processing Unit","Computer Personal Utility","Core Program Unit","Central Power User"]'::jsonb, 0, 'CPU, Merkezi İşlem Birimi anlamına gelir.'),
('Doğa', 'Arıların çiçeklerden topladığı temel besin hangisidir?', '["Nektar","Kum","Yaprak","Reçine"]'::jsonb, 0, 'Arılar nektar toplar ve bal üretiminde kullanır.'),
('Tarih', 'İstanbul hangi yıl fethedilmiştir?', '["1071","1299","1453","1517"]'::jsonb, 2, 'İstanbul 1453 yılında fethedilmiştir.'),
('Bilim', 'İnsan vücudundaki en büyük organ hangisidir?', '["Karaciğer","Deri","Akciğer","Kalp"]'::jsonb, 1, 'Deri, insan vücudunun en büyük organıdır.'),
('Edebiyat', 'Küçük Prens kitabının yazarı kimdir?', '["Jules Verne","Antoine de Saint-Exupéry","Victor Hugo","Albert Camus"]'::jsonb, 1, 'Küçük Prens, Antoine de Saint-Exupéry tarafından yazılmıştır.'),
('Bilim', 'Ses boşlukta yayılabilir mi?', '["Evet, her zaman","Hayır, yayılamaz","Sadece çok yavaş","Sadece geceleri"]'::jsonb, 1, 'Sesin yayılması için maddesel bir ortama ihtiyaç vardır.'),
('Coğrafya', 'Nil Nehri hangi kıtadadır?', '["Asya","Avrupa","Afrika","Güney Amerika"]'::jsonb, 2, 'Nil Nehri Afrika kıtasındadır.'),
('Teknoloji', 'Aşağıdakilerden hangisi bir programlama dilidir?', '["HTTP","Python","HTML","JSON"]'::jsonb, 1, 'Python genel amaçlı bir programlama dilidir.'),
('Spor', 'Olimpiyat halkaları kaç tanedir?', '["4","5","6","7"]'::jsonb, 1, 'Olimpiyat sembolünde beş halka bulunur.'),
('Bilim', 'Dünya''nın doğal uydusunun adı nedir?', '["Europa","Titan","Ay","Phobos"]'::jsonb, 2, 'Dünya''nın doğal uydusu Ay''dır.')
on conflict (question) do nothing;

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
  where id = (v_session.state ->> 'question_id')::uuid;

  if not found then raise exception 'quiz_question_not_found'; end if;

  return jsonb_build_object(
    'question_id', v_question.id,
    'category', v_question.category,
    'question', v_question.question,
    'options', v_question.options,
    'question_number', coalesce((v_session.state ->> 'question_number')::integer, 1),
    'total_questions', coalesce((v_session.state ->> 'total_questions')::integer, 10),
    'question_started_at', v_session.state ->> 'question_started_at',
    'duration_seconds', coalesce((v_session.state ->> 'duration_seconds')::integer, 15)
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

  select * into v_session from public.game_sessions
  where room_id = p_room_id and game_key = 'quick_quiz' for update;
  if not found then raise exception 'quiz_session_not_found'; end if;

  if (select status from public.rooms where id = p_room_id) <> 'playing' then
    raise exception 'game_not_active';
  end if;

  select * into v_question from public.quiz_questions
  where id = (v_session.state ->> 'question_id')::uuid;
  if not found then raise exception 'quiz_question_not_found'; end if;

  v_started_at := (v_session.state ->> 'question_started_at')::timestamptz;
  if now() > v_started_at + make_interval(secs => coalesce((v_session.state ->> 'duration_seconds')::integer, 15)) then
    raise exception 'answer_time_expired';
  end if;

  v_correct := p_selected_index = v_question.correct_index;
  if v_correct then
    v_elapsed := greatest(0, extract(epoch from (now() - v_started_at)));
    v_points := 100 + greatest(0, 50 - floor(v_elapsed * 3)::integer);
  end if;

  insert into public.quiz_answers (room_id, user_id, question_id, selected_index, is_correct, points_awarded)
  values (p_room_id, v_user_id, v_question.id, p_selected_index, v_correct, v_points)
  on conflict (room_id, user_id, question_id) do nothing;

  if not found then raise exception 'already_answered'; end if;

  if v_points > 0 then
    insert into public.quiz_scores as current_score (room_id, user_id, score)
    values (p_room_id, v_user_id, v_points)
    on conflict (room_id, user_id) do update
      set score = current_score.score + excluded.score,
          updated_at = now();
  else
    insert into public.quiz_scores (room_id, user_id, score)
    values (p_room_id, v_user_id, 0)
    on conflict (room_id, user_id) do nothing;
  end if;

  select score into v_total from public.quiz_scores
  where room_id = p_room_id and user_id = v_user_id;

  return jsonb_build_object(
    'correct', v_correct,
    'correct_index', v_question.correct_index,
    'points_awarded', v_points,
    'total_score', coalesce(v_total, 0),
    'explanation', v_question.explanation
  );
end;
$$;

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

  v_number := coalesce((v_session.state ->> 'question_number')::integer, 1);
  v_total := coalesce((v_session.state ->> 'total_questions')::integer, 10);
  if v_number >= v_total then
    update public.rooms set status = 'finished' where id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;

  v_asked := coalesce(v_session.state -> 'asked_ids', '[]'::jsonb);
  select q.id into v_question_id
  from public.quiz_questions q
  where not (v_asked @> jsonb_build_array(q.id::text))
  order by random()
  limit 1;

  if v_question_id is null then
    update public.rooms set status = 'finished' where id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;

  v_asked := v_asked || jsonb_build_array(v_question_id::text);
  update public.game_sessions
  set current_round = v_number + 1,
      state = jsonb_build_object(
        'question_id', v_question_id,
        'question_number', v_number + 1,
        'total_questions', v_total,
        'duration_seconds', 15,
        'question_started_at', now(),
        'asked_ids', v_asked
      ),
      updated_at = now()
  where room_id = p_room_id;

  return jsonb_build_object('finished', false, 'question_number', v_number + 1);
end;
$$;

-- Replace room start so the first question and score rows are ready atomically.
create or replace function public.start_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_question_id uuid;
  v_asked jsonb := '[]'::jsonb;
  v_player record;
begin
  if v_user_id is null then raise exception 'authentication_required'; end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;
  if (select count(*) from public.room_players where room_id = p_room_id) < 2 then
    raise exception 'need_two_players';
  end if;

  if v_room.game_key = 'quick_quiz' then
    select id into v_question_id from public.quiz_questions order by random() limit 1;
    if v_question_id is null then raise exception 'quiz_questions_empty'; end if;
    v_asked := jsonb_build_array(v_question_id::text);
  end if;

  insert into public.game_sessions (room_id, game_key, state, current_round, started_at)
  values (
    p_room_id,
    v_room.game_key,
    case when v_room.game_key = 'quick_quiz' then
      jsonb_build_object(
        'question_id', v_question_id,
        'question_number', 1,
        'total_questions', 10,
        'duration_seconds', 15,
        'question_started_at', now(),
        'asked_ids', v_asked
      )
    else '{}'::jsonb end,
    1,
    now()
  )
  on conflict (room_id) do update
    set game_key = excluded.game_key,
        state = excluded.state,
        current_round = excluded.current_round,
        started_at = excluded.started_at,
        updated_at = now();

  for v_player in select user_id from public.room_players where room_id = p_room_id loop
    insert into public.quiz_scores (room_id, user_id, score)
    values (p_room_id, v_player.user_id, 0)
    on conflict (room_id, user_id) do update set score = 0, updated_at = now();
  end loop;

  delete from public.quiz_answers where room_id = p_room_id;
  update public.rooms set status = 'playing' where id = p_room_id;
end;
$$;

revoke all on function public.get_current_quiz_question(uuid) from public;
revoke all on function public.submit_quiz_answer(uuid, integer) from public;
revoke all on function public.advance_quiz_question(uuid) from public;
grant execute on function public.get_current_quiz_question(uuid) to authenticated;
grant execute on function public.submit_quiz_answer(uuid, integer) to authenticated;
grant execute on function public.advance_quiz_question(uuid) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'quiz_scores'
  ) then
    alter publication supabase_realtime add table public.quiz_scores;
  end if;
end;
$$;



-- ============================================================================
-- supabase/migrations/0004_undercover_game.sql
-- ============================================================================

-- ODA Gizli Kimlik: private role cards and server-validated voting.
-- Secret roles/words and individual votes are never readable through client table queries.

create table if not exists public.undercover_word_pairs (
  id uuid primary key default gen_random_uuid(),
  category text not null,
  civilian_word text not null,
  undercover_word text not null
);

create table if not exists public.undercover_roles (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role_key text not null check (role_key in ('civilian', 'undercover')),
  secret_word text not null,
  is_eliminated boolean not null default false,
  primary key (room_id, user_id)
);

create table if not exists public.undercover_votes (
  room_id uuid not null references public.rooms(id) on delete cascade,
  round_number integer not null,
  voter_id uuid not null references auth.users(id) on delete cascade,
  target_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (room_id, round_number, voter_id),
  check (voter_id <> target_id)
);

alter table public.undercover_word_pairs enable row level security;
alter table public.undercover_roles enable row level security;
alter table public.undercover_votes enable row level security;

-- These tables intentionally have no client SELECT policies.
insert into public.undercover_word_pairs (category, civilian_word, undercover_word) values
('Yiyecek', 'Pizza', 'Lahmacun'),
('Yiyecek', 'Hamburger', 'Döner'),
('Yiyecek', 'Dondurma', 'Milkshake'),
('Mekan', 'Sinema', 'Tiyatro'),
('Mekan', 'Hastane', 'Eczane'),
('Eşya', 'Yastık', 'Yorgan'),
('Eşya', 'Valiz', 'Sırt çantası'),
('Teknoloji', 'Tablet', 'Dizüstü bilgisayar'),
('Teknoloji', 'Kulaklık', 'Hoparlör'),
('Hayvan', 'Kedi', 'Köpek'),
('Hayvan', 'Yunus', 'Balina'),
('Spor', 'Futbol', 'Basketbol'),
('Spor', 'Tenis', 'Badminton'),
('Ulaşım', 'Tren', 'Metro'),
('Ulaşım', 'Bisiklet', 'Motosiklet'),
('Doğa', 'Şelale', 'Nehir'),
('Meslek', 'Pilot', 'Kabin memuru'),
('Giyim', 'Mont', 'Kaban'),
('Müzik', 'Gitar', 'Ukulele'),
('Günlük hayat', 'Kahve', 'Çay')
on conflict do nothing;

create or replace function public.get_my_undercover_card(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions%rowtype;
  v_room public.rooms%rowtype;
  v_role public.undercover_roles%rowtype;
  v_round integer;
  v_players jsonb;
  v_revealed jsonb := '[]'::jsonb;
  v_has_voted boolean;
  v_votes_received integer;
  v_active_players integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id;
  if not found or v_room.game_key <> 'undercover' then
    raise exception 'undercover_session_not_found';
  end if;

  select * into v_session from public.game_sessions where room_id = p_room_id;
  if not found then raise exception 'undercover_session_not_found'; end if;

  select * into v_role from public.undercover_roles
  where room_id = p_room_id and user_id = auth.uid();
  if not found then raise exception 'undercover_role_not_found'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', rp.user_id,
    'display_name', rp.display_name,
    'is_eliminated', ur.is_eliminated
  ) order by rp.joined_at), '[]'::jsonb)
  into v_players
  from public.room_players rp
  join public.undercover_roles ur
    on ur.room_id = rp.room_id and ur.user_id = rp.user_id
  where rp.room_id = p_room_id;

  select count(*) into v_active_players
  from public.undercover_roles
  where room_id = p_room_id and not is_eliminated;

  select count(*) into v_votes_received
  from public.undercover_votes
  where room_id = p_room_id and round_number = v_round;

  select exists (
    select 1 from public.undercover_votes
    where room_id = p_room_id
      and round_number = v_round
      and voter_id = auth.uid()
  ) into v_has_voted;

  if v_room.status = 'finished' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'user_id', rp.user_id,
      'display_name', rp.display_name,
      'role_key', ur.role_key,
      'secret_word', ur.secret_word,
      'is_eliminated', ur.is_eliminated
    ) order by rp.joined_at), '[]'::jsonb)
    into v_revealed
    from public.room_players rp
    join public.undercover_roles ur
      on ur.room_id = rp.room_id and ur.user_id = rp.user_id
    where rp.room_id = p_room_id;
  end if;

  return jsonb_build_object(
    'my_user_id', auth.uid(),
    'my_role', v_role.role_key,
    'my_word', v_role.secret_word,
    'category', v_session.state ->> 'category',
    'phase', v_session.state ->> 'phase',
    'round', v_round,
    'votes_received', coalesce(v_votes_received, 0),
    'active_players', coalesce(v_active_players, 0),
    'has_voted', v_has_voted,
    'players', v_players,
    'last_result', v_session.state -> 'last_result',
    'winner', v_session.state ->> 'winner',
    'revealed_roles', v_revealed
  );
end;
$$;

create or replace function public.start_undercover_voting(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found or v_room.game_key <> 'undercover' then raise exception 'undercover_session_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  if v_room.status <> 'playing' then raise exception 'game_not_active'; end if;

  select * into v_session from public.game_sessions where room_id = p_room_id for update;
  if v_session.state ->> 'phase' <> 'describing' then raise exception 'invalid_game_phase'; end if;

  update public.game_sessions
  set state = jsonb_set(v_session.state, '{phase}', '"voting"'::jsonb, true),
      updated_at = now()
  where room_id = p_room_id;
end;
$$;

create or replace function public.submit_undercover_vote(p_room_id uuid, p_target_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_session public.game_sessions%rowtype;
  v_round integer;
  v_votes integer;
  v_active integer;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_session from public.game_sessions
  where room_id = p_room_id and game_key = 'undercover' for update;
  if not found then raise exception 'undercover_session_not_found'; end if;
  if (select status from public.rooms where id = p_room_id) <> 'playing' then raise exception 'game_not_active'; end if;
  if v_session.state ->> 'phase' <> 'voting' then raise exception 'voting_not_open'; end if;

  if not exists (
    select 1 from public.undercover_roles
    where room_id = p_room_id and user_id = v_user_id and not is_eliminated
  ) then raise exception 'player_eliminated'; end if;

  if p_target_id = v_user_id or not exists (
    select 1 from public.undercover_roles
    where room_id = p_room_id and user_id = p_target_id and not is_eliminated
  ) then raise exception 'invalid_vote_target'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  insert into public.undercover_votes (room_id, round_number, voter_id, target_id)
  values (p_room_id, v_round, v_user_id, p_target_id)
  on conflict (room_id, round_number, voter_id) do nothing;

  if not found then raise exception 'already_voted'; end if;

  select count(*) into v_votes from public.undercover_votes
  where room_id = p_room_id and round_number = v_round;
  select count(*) into v_active from public.undercover_roles
  where room_id = p_room_id and not is_eliminated;

  update public.game_sessions
  set state = jsonb_set(v_session.state, '{votes_received}', to_jsonb(v_votes), true),
      updated_at = now()
  where room_id = p_room_id;

  return jsonb_build_object('votes_received', v_votes, 'active_players', v_active);
end;
$$;

create or replace function public.resolve_undercover_voting(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_round integer;
  v_active integer;
  v_votes integer;
  v_top_count integer;
  v_top_targets integer;
  v_eliminated_id uuid;
  v_eliminated_name text;
  v_summary jsonb;
  v_undercover_left integer;
  v_civilian_left integer;
  v_winner text;
  v_result jsonb;
  v_next_state jsonb;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found or v_room.game_key <> 'undercover' then raise exception 'undercover_session_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  if v_room.status <> 'playing' then raise exception 'game_not_active'; end if;

  select * into v_session from public.game_sessions where room_id = p_room_id for update;
  if v_session.state ->> 'phase' <> 'voting' then raise exception 'voting_not_open'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  select count(*) into v_active from public.undercover_roles
  where room_id = p_room_id and not is_eliminated;
  select count(*) into v_votes from public.undercover_votes
  where room_id = p_room_id and round_number = v_round;

  if v_votes < v_active then raise exception 'votes_incomplete'; end if;

  select max(vote_count) into v_top_count
  from (
    select count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally;

  -- Determine whether the highest vote total is tied.
  select count(*) into v_top_targets
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  where vote_count = v_top_count;

  if v_top_targets = 1 then
    select v.target_id, rp.display_name
    into v_eliminated_id, v_eliminated_name
    from public.undercover_votes v
    join public.room_players rp
      on rp.room_id = v.room_id and rp.user_id = v.target_id
    where v.room_id = p_room_id and v.round_number = v_round
    group by v.target_id, rp.display_name
    having count(*) = v_top_count
    limit 1;

    update public.undercover_roles
    set is_eliminated = true
    where room_id = p_room_id and user_id = v_eliminated_id;
  end if;

  select count(*) into v_undercover_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'undercover' and not is_eliminated;

  select count(*) into v_civilian_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'civilian' and not is_eliminated;

  if v_undercover_left = 0 then
    v_winner := 'civilians';
  elsif v_undercover_left >= v_civilian_left then
    v_winner := 'undercover';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', tally.target_id,
    'display_name', rp.display_name,
    'votes', tally.vote_count
  ) order by tally.vote_count desc, rp.display_name), '[]'::jsonb)
  into v_summary
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  join public.room_players rp
    on rp.room_id = p_room_id and rp.user_id = tally.target_id;

  v_result := jsonb_build_object(
    'round', v_round,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'eliminated_user_id', v_eliminated_id,
    'eliminated_name', v_eliminated_name,
    'vote_summary', v_summary
  );

  v_next_state := v_session.state || jsonb_build_object(
    'last_result', v_result,
    'winner', v_winner,
    'phase', case when v_winner is null then 'describing' else 'results' end,
    'round', case when v_winner is null then v_round + 1 else v_round end,
    'votes_received', 0
  );

  update public.game_sessions
  set state = v_next_state,
      current_round = case when v_winner is null then v_round + 1 else v_round end,
      updated_at = now()
  where room_id = p_room_id;

  if v_winner is not null then
    update public.rooms set status = 'finished' where id = p_room_id;
  end if;

  return jsonb_build_object(
    'winner', v_winner,
    'eliminated_name', v_eliminated_name,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'vote_summary', v_summary
  );
end;
$$;

-- Replace start_room with game-specific initialization for Quick Quiz and Gizli Kimlik.
create or replace function public.start_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_question_id uuid;
  v_asked jsonb := '[]'::jsonb;
  v_player record;
  v_player_ids uuid[];
  v_player_count integer;
  v_undercover_count integer;
  v_pair public.undercover_word_pairs%rowtype;
  v_index integer;
begin
  if v_user_id is null then raise exception 'authentication_required'; end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;

  select count(*) into v_player_count from public.room_players where room_id = p_room_id;
  if v_player_count < 2 then raise exception 'need_two_players'; end if;

  if v_room.game_key = 'undercover' and v_player_count < 3 then
    raise exception 'need_three_players';
  end if;

  if v_room.game_key = 'quick_quiz' then
    select id into v_question_id from public.quiz_questions order by random() limit 1;
    if v_question_id is null then raise exception 'quiz_questions_empty'; end if;
    v_asked := jsonb_build_array(v_question_id::text);
  elsif v_room.game_key = 'undercover' then
    select array_agg(user_id order by random()) into v_player_ids
    from public.room_players where room_id = p_room_id;

    v_undercover_count := case
      when v_player_count >= 12 then 3
      when v_player_count >= 7 then 2
      else 1
    end;

    select * into v_pair from public.undercover_word_pairs order by random() limit 1;
    if v_pair.id is null then raise exception 'undercover_words_empty'; end if;

    delete from public.undercover_votes where room_id = p_room_id;
    delete from public.undercover_roles where room_id = p_room_id;

    for v_index in 1..array_length(v_player_ids, 1) loop
      insert into public.undercover_roles (room_id, user_id, role_key, secret_word)
      values (
        p_room_id,
        v_player_ids[v_index],
        case when v_index <= v_undercover_count then 'undercover' else 'civilian' end,
        case when v_index <= v_undercover_count then v_pair.undercover_word else v_pair.civilian_word end
      );
    end loop;
  end if;

  insert into public.game_sessions (room_id, game_key, state, current_round, started_at)
  values (
    p_room_id,
    v_room.game_key,
    case
      when v_room.game_key = 'quick_quiz' then jsonb_build_object(
        'question_id', v_question_id,
        'question_number', 1,
        'total_questions', 10,
        'duration_seconds', 15,
        'question_started_at', now(),
        'asked_ids', v_asked
      )
      when v_room.game_key = 'undercover' then jsonb_build_object(
        'phase', 'describing',
        'round', 1,
        'votes_received', 0,
        'category', v_pair.category
      )
      else '{}'::jsonb
    end,
    1,
    now()
  )
  on conflict (room_id) do update
    set game_key = excluded.game_key,
        state = excluded.state,
        current_round = excluded.current_round,
        started_at = excluded.started_at,
        updated_at = now();

  if v_room.game_key = 'quick_quiz' then
    for v_player in select user_id from public.room_players where room_id = p_room_id loop
      insert into public.quiz_scores (room_id, user_id, score)
      values (p_room_id, v_player.user_id, 0)
      on conflict (room_id, user_id) do update set score = 0, updated_at = now();
    end loop;
    delete from public.quiz_answers where room_id = p_room_id;
  end if;

  update public.rooms set status = 'playing' where id = p_room_id;
end;
$$;

revoke all on function public.get_my_undercover_card(uuid) from public;
revoke all on function public.start_undercover_voting(uuid) from public;
revoke all on function public.submit_undercover_vote(uuid, uuid) from public;
revoke all on function public.resolve_undercover_voting(uuid) from public;
grant execute on function public.get_my_undercover_card(uuid) to authenticated;
grant execute on function public.start_undercover_voting(uuid) to authenticated;
grant execute on function public.submit_undercover_vote(uuid, uuid) to authenticated;
grant execute on function public.resolve_undercover_voting(uuid) to authenticated;
revoke all on function public.start_room(uuid) from public;
grant execute on function public.start_room(uuid) to authenticated;



-- ============================================================================
-- supabase/migrations/0005_charades_game.sql
-- ============================================================================

-- Anlat Bakalım: private cards, alternating teams and server-side scoring.
create table if not exists public.charades_deck (
  id bigint generated by default as identity primary key,
  category text not null default 'Genel',
  target_word text not null,
  forbidden_words text[] not null default '{}'
);
create table if not exists public.charades_scores (
  room_id uuid not null references public.rooms(id) on delete cascade,
  team smallint not null check (team in (1,2)),
  score integer not null default 0,
  primary key (room_id, team)
);
create table if not exists public.charades_private_cards (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null,
  target_word text not null,
  forbidden_words text[] not null,
  category text not null,
  updated_at timestamptz not null default now(),
  primary key (room_id, user_id)
);
alter table public.charades_deck enable row level security;
alter table public.charades_scores enable row level security;
alter table public.charades_private_cards enable row level security;
drop policy if exists charades_scores_member_read on public.charades_scores;
create policy charades_scores_member_read on public.charades_scores
for select to authenticated using (public.is_room_member(room_id));
-- No client policies for deck or private cards.

insert into public.charades_deck(category,target_word,forbidden_words) values
('Günlük Hayat','Diş fırçası',array['diş','macun','banyo']),
('Günlük Hayat','Çamaşır makinesi',array['çamaşır','deterjan','yıkamak']),
('Günlük Hayat','Alarm',array['saat','uyandırmak','ses']),
('Yiyecek','Lahmacun',array['kıyma','hamur','fırın']),
('Yiyecek','Karpuz',array['meyve','kırmızı','çekirdek']),
('Yiyecek','Patlamış mısır',array['sinema','mısır','tencere']),
('Hayvan','Zürafa',array['boyun','uzun','benek']),
('Hayvan','Penguen',array['kuş','buz','Antarktika']),
('Hayvan','Ahtapot',array['deniz','kol','sekiz']),
('Meslek','Astronot',array['uzay','roket','gezegen']),
('Meslek','İtfaiyeci',array['yangın','su','hortum']),
('Meslek','Aşçı',array['yemek','mutfak','şef']),
('Teknoloji','Klavye',array['tuş','bilgisayar','yazmak']),
('Teknoloji','Drone',array['uçmak','kamera','kumanda']),
('Spor','Basketbol',array['top','pota','saha']),
('Spor','Kayak',array['kar','dağ','kış']),
('Eşya','Şemsiye',array['yağmur','ıslanmak','açmak']),
('Eşya','Valiz',array['seyahat','bavul','tekerlek']),
('Doğa','Gökkuşağı',array['renk','yağmur','güneş']),
('Doğa','Volkan',array['lav','yanardağ','patlamak']),
('Ulaşım','Denizaltı',array['deniz','su','gemi']),
('Ulaşım','Tramvay',array['ray','şehir','elektrik']),
('Film ve Eğlence','Korsan',array['gemi','hazine','deniz']),
('Film ve Eğlence','Sihirbaz',array['şapka','numara','tavşan']),
('Günlük Hayat','Asansör',array['kat','bina','düğme']),
('Günlük Hayat','Buzdolabı',array['soğuk','mutfak','yiyecek']),
('Hayvan','Bukalemun',array['renk','kertenkele','dil']),
('Müzik','Davul',array['ritim','baget','müzik']),
('Spor','Maraton',array['koşu','mesafe','yarış']),
('Yiyecek','Baklava',array['tatlı','şerbet','fıstık'])
on conflict do nothing;

create or replace function public.start_charades_game(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms%rowtype;
  v_player_ids uuid[];
  v_count integer;
  v_first uuid;
  v_card public.charades_deck%rowtype;
  i integer;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  select * into v_room from public.rooms where id=p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> auth.uid() then raise exception 'host_only'; end if;
  if v_room.game_key <> 'charades' then raise exception 'wrong_game'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;
  select array_agg(user_id order by joined_at), count(*) into v_player_ids,v_count
    from public.room_players where room_id=p_room_id;
  if v_count < 2 then raise exception 'need_two_players'; end if;
  select * into v_card from public.charades_deck order by random() limit 1;
  if v_card.id is null then raise exception 'charades_deck_empty'; end if;
  delete from public.charades_private_cards where room_id=p_room_id;
  delete from public.charades_scores where room_id=p_room_id;
  insert into public.charades_scores(room_id,team,score) values(p_room_id,1,0),(p_room_id,2,0);
  for i in 1..v_count loop
    if i=1 then v_first:=v_player_ids[i]; end if;
  end loop;
  insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category)
  values(p_room_id,v_first,v_card.target_word,v_card.forbidden_words,v_card.category);
  insert into public.game_sessions(room_id,game_key,state,current_round,started_at)
  values(p_room_id,'charades',jsonb_build_object(
    'player_order',to_jsonb(v_player_ids),'turn_index',0,
    'current_player_id',v_first,'current_team',1,'turn_seconds',60,
    'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds',
    'round_number',1,'turn_count',0,'max_turns',v_count*2,'phase','playing','correct_count',0
  ),1,now())
  on conflict(room_id) do update set game_key='charades',state=excluded.state,current_round=1,started_at=now(),updated_at=now();
  update public.rooms set status='playing' where id=p_room_id;
end; $$;

create or replace function public.get_my_charades_state(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  r public.rooms%rowtype;
  me uuid:=auth.uid();
  players jsonb;
  scores jsonb;
  card jsonb:='null'::jsonb;
begin
  if me is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into r from public.rooms where id=p_room_id;
  if not found or r.game_key<>'charades' then raise exception 'charades_session_not_found'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades';
  if not found then raise exception 'charades_session_not_found'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',rp.user_id,'display_name',rp.display_name,
    'team',case when array_position(array(select jsonb_array_elements_text(s.state->'player_order')),rp.user_id::text)%2=1 then 1 else 2 end
  ) order by rp.joined_at),'[]'::jsonb)
  into players from public.room_players rp where rp.room_id=p_room_id;
  select coalesce(jsonb_agg(jsonb_build_object('team',team,'score',score) order by team),'[]'::jsonb)
  into scores from public.charades_scores where room_id=p_room_id;
  if s.state->>'current_player_id'=me::text then
    select jsonb_build_object('target_word',target_word,'forbidden_words',to_jsonb(forbidden_words),'category',category)
    into card from public.charades_private_cards where room_id=p_room_id and user_id=me;
  end if;
  return jsonb_build_object(
    'my_user_id',me,'current_player_id',s.state->>'current_player_id',
    'current_team',(s.state->>'current_team')::integer,
    'phase',s.state->>'phase','turn_ends_at',s.state->>'turn_ends_at','turn_started_at',s.state->>'turn_started_at',
    'turn_seconds',s.state->>'turn_seconds','round_number',s.state->>'round_number',
    'correct_count',s.state->>'correct_count','players',players,'scores',scores,'my_card',card
  );
end; $$;

create or replace function public.charades_card_action(p_room_id uuid,p_action text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  c public.charades_deck%rowtype;
  team_no integer;
  score_now integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  if p_action not in ('correct','skip') then raise exception 'invalid_action'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades' for update;
  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
  if s.state->>'current_player_id'<>auth.uid()::text then raise exception 'not_your_turn'; end if;
  if now()>(s.state->>'turn_ends_at')::timestamptz then raise exception 'turn_expired'; end if;
  team_no:=(s.state->>'current_team')::integer;
  if p_action='correct' then
    update public.charades_scores set score=score+1 where room_id=p_room_id and team=team_no;
    update public.game_sessions set state=jsonb_set(state,'{correct_count}',to_jsonb(coalesce((state->>'correct_count')::integer,0)+1),true),updated_at=now()
      where room_id=p_room_id;
  end if;
  select * into c from public.charades_deck order by random() limit 1;
  update public.charades_private_cards set target_word=c.target_word,forbidden_words=c.forbidden_words,category=c.category,updated_at=now()
    where room_id=p_room_id and user_id=auth.uid();
  select score into score_now from public.charades_scores where room_id=p_room_id and team=team_no;
  return jsonb_build_object('team_score',score_now);
end; $$;

create or replace function public.finish_charades_turn(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  ids text[];
  idx integer;
  next_id uuid;
  next_team integer;
  c public.charades_deck%rowtype;
  next_turn_count integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  if not exists(select 1 from public.rooms where id=p_room_id and host_id=auth.uid()) then raise exception 'host_only'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades' for update;
  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase'='finished' then raise exception 'game_already_finished'; end if;

  next_turn_count:=coalesce((s.state->>'turn_count')::integer,0)+1;
  if next_turn_count >= coalesce((s.state->>'max_turns')::integer,0) then
    update public.game_sessions
      set state=state||jsonb_build_object('phase','finished','turn_count',next_turn_count,'turn_ends_at',now()),
          updated_at=now()
      where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  ids:=array(select jsonb_array_elements_text(s.state->'player_order'));
  idx:=((s.state->>'turn_index')::integer+1)%array_length(ids,1);
  next_id:=ids[idx+1]::uuid;
  next_team:=case when (idx%2)=0 then 1 else 2 end;
  select * into c from public.charades_deck order by random() limit 1;
  insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category)
  values(p_room_id,next_id,c.target_word,c.forbidden_words,c.category)
  on conflict(room_id,user_id) do update set target_word=excluded.target_word,forbidden_words=excluded.forbidden_words,category=excluded.category,updated_at=now();
  update public.game_sessions set state=state||jsonb_build_object(
    'turn_index',idx,'current_player_id',next_id,'current_team',next_team,
    'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds',
    'turn_count',next_turn_count,
    'round_number',(s.state->>'round_number')::integer+1,'correct_count',0
  ),current_round=idx+1,updated_at=now() where room_id=p_room_id;
end; $$;

revoke all on function public.start_charades_game(uuid) from public;
revoke all on function public.get_my_charades_state(uuid) from public;
revoke all on function public.charades_card_action(uuid,text) from public;
revoke all on function public.finish_charades_turn(uuid) from public;
grant execute on function public.start_charades_game(uuid) to authenticated;
grant execute on function public.get_my_charades_state(uuid) to authenticated;
grant execute on function public.charades_card_action(uuid,text) to authenticated;
grant execute on function public.finish_charades_turn(uuid) to authenticated;


-- Publish score changes so every device refreshes the shared scoreboard.
do $$
begin
  alter publication supabase_realtime add table public.charades_scores;
exception
  when duplicate_object then null;
end $$;



-- ============================================================================
-- supabase/migrations/0006_room_presence_and_host_handoff.sql
-- ============================================================================

-- ODA room presence, graceful leave and deterministic host handoff.
alter table public.room_players
  add column if not exists last_seen_at timestamptz not null default now(),
  add column if not exists is_connected boolean not null default true;

create index if not exists idx_room_players_presence
  on public.room_players(room_id, is_connected, last_seen_at, joined_at);

create or replace function public.heartbeat_room(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_next_host uuid;
begin
  if v_user_id is null then raise exception 'authentication_required'; end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if not exists (
    select 1 from public.room_players
    where room_id = p_room_id and user_id = v_user_id
  ) then raise exception 'room_membership_required'; end if;

  update public.room_players
  set last_seen_at = now(), is_connected = true
  where room_id = p_room_id and user_id = v_user_id;

  update public.room_players
  set is_connected = false
  where room_id = p_room_id
    and is_connected = true
    and last_seen_at < now() - interval '60 seconds';

  if not exists (
    select 1 from public.room_players
    where room_id = p_room_id
      and user_id = v_room.host_id
      and is_connected = true
      and last_seen_at >= now() - interval '60 seconds'
  ) then
    select user_id into v_next_host
    from public.room_players
    where room_id = p_room_id
      and is_connected = true
      and last_seen_at >= now() - interval '60 seconds'
    order by joined_at, user_id
    limit 1;

    if v_next_host is not null then
      update public.rooms set host_id = v_next_host where id = p_room_id;
      update public.room_players
      set is_host = (user_id = v_next_host)
      where room_id = p_room_id;
    end if;
  end if;

  return jsonb_build_object(
    'host_id', (select host_id from public.rooms where id = p_room_id),
    'is_host', exists (
      select 1 from public.rooms
      where id = p_room_id and host_id = v_user_id
    )
  );
end;
$$;

create or replace function public.leave_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_next_host uuid;
begin
  if v_user_id is null then raise exception 'authentication_required'; end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then return; end if;

  if not exists (
    select 1 from public.room_players
    where room_id = p_room_id and user_id = v_user_id
  ) then return; end if;

  if v_room.status = 'waiting' then
    delete from public.room_players
    where room_id = p_room_id and user_id = v_user_id;
  else
    update public.room_players
    set is_connected = false, last_seen_at = now(), is_host = false
    where room_id = p_room_id and user_id = v_user_id;
  end if;

  if v_room.host_id = v_user_id then
    select user_id into v_next_host
    from public.room_players
    where room_id = p_room_id
      and is_connected = true
      and last_seen_at >= now() - interval '60 seconds'
      and user_id <> v_user_id
    order by joined_at, user_id
    limit 1;

    if v_next_host is not null then
      update public.rooms set host_id = v_next_host where id = p_room_id;
      update public.room_players
      set is_host = (user_id = v_next_host)
      where room_id = p_room_id;
    else
      update public.rooms set status = 'finished' where id = p_room_id;
    end if;
  end if;
end;
$$;

revoke all on function public.heartbeat_room(uuid) from public;
revoke all on function public.leave_room(uuid) from public;
grant execute on function public.heartbeat_room(uuid) to authenticated;
grant execute on function public.leave_room(uuid) to authenticated;



-- ============================================================================
-- supabase/migrations/0007_undercover_disconnect_handling.sql
-- ============================================================================

-- Handle disconnected players during Gizli Kimlik rounds.
create or replace function public.get_my_undercover_card(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions%rowtype;
  v_room public.rooms%rowtype;
  v_role public.undercover_roles%rowtype;
  v_round integer;
  v_players jsonb;
  v_revealed jsonb := '[]'::jsonb;
  v_has_voted boolean;
  v_votes_received integer;
  v_active_players integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id;
  if not found or v_room.game_key <> 'undercover' then
    raise exception 'undercover_session_not_found';
  end if;

  select * into v_session from public.game_sessions where room_id = p_room_id;
  if not found then raise exception 'undercover_session_not_found'; end if;

  select * into v_role from public.undercover_roles
  where room_id = p_room_id and user_id = auth.uid();
  if not found then raise exception 'undercover_role_not_found'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', rp.user_id,
    'display_name', rp.display_name,
    'is_eliminated', ur.is_eliminated,
    'is_connected', (rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds')
  ) order by rp.joined_at), '[]'::jsonb)
  into v_players
  from public.room_players rp
  join public.undercover_roles ur
    on ur.room_id = rp.room_id and ur.user_id = rp.user_id
  where rp.room_id = p_room_id;

  select count(*) into v_active_players
  from public.undercover_roles ur
  join public.room_players rp on rp.room_id = ur.room_id and rp.user_id = ur.user_id
  where ur.room_id = p_room_id and not ur.is_eliminated
    and rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds';

  select count(*) into v_votes_received
  from public.undercover_votes v
  join public.room_players voter on voter.room_id = v.room_id and voter.user_id = v.voter_id
  join public.room_players target on target.room_id = v.room_id and target.user_id = v.target_id
  join public.undercover_roles voter_role on voter_role.room_id = v.room_id and voter_role.user_id = v.voter_id
  join public.undercover_roles target_role on target_role.room_id = v.room_id and target_role.user_id = v.target_id
  where v.room_id = p_room_id and v.round_number = v_round
    and not voter_role.is_eliminated and not target_role.is_eliminated
    and voter.is_connected and voter.last_seen_at >= now() - interval '60 seconds'
    and target.is_connected and target.last_seen_at >= now() - interval '60 seconds';

  select exists (
    select 1 from public.undercover_votes
    where room_id = p_room_id
      and round_number = v_round
      and voter_id = auth.uid()
  ) into v_has_voted;

  if v_room.status = 'finished' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'user_id', rp.user_id,
      'display_name', rp.display_name,
      'role_key', ur.role_key,
      'secret_word', ur.secret_word,
      'is_eliminated', ur.is_eliminated
    ) order by rp.joined_at), '[]'::jsonb)
    into v_revealed
    from public.room_players rp
    join public.undercover_roles ur
      on ur.room_id = rp.room_id and ur.user_id = rp.user_id
    where rp.room_id = p_room_id;
  end if;

  return jsonb_build_object(
    'my_user_id', auth.uid(),
    'my_role', v_role.role_key,
    'my_word', v_role.secret_word,
    'category', v_session.state ->> 'category',
    'phase', v_session.state ->> 'phase',
    'round', v_round,
    'votes_received', coalesce(v_votes_received, 0),
    'active_players', coalesce(v_active_players, 0),
    'has_voted', v_has_voted,
    'players', v_players,
    'last_result', v_session.state -> 'last_result',
    'winner', v_session.state ->> 'winner',
    'revealed_roles', v_revealed
  );
end;
$$;

create or replace function public.submit_undercover_vote(p_room_id uuid, p_target_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_session public.game_sessions%rowtype;
  v_round integer;
  v_votes integer;
  v_active integer;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_session from public.game_sessions
  where room_id = p_room_id and game_key = 'undercover' for update;
  if not found then raise exception 'undercover_session_not_found'; end if;
  if (select status from public.rooms where id = p_room_id) <> 'playing' then raise exception 'game_not_active'; end if;
  if v_session.state ->> 'phase' <> 'voting' then raise exception 'voting_not_open'; end if;

  if not exists (
    select 1 from public.undercover_roles ur
    join public.room_players rp on rp.room_id = ur.room_id and rp.user_id = ur.user_id
    where ur.room_id = p_room_id and ur.user_id = v_user_id and not ur.is_eliminated
      and rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds'
  ) then raise exception 'player_eliminated_or_disconnected'; end if;

  if p_target_id = v_user_id or not exists (
    select 1 from public.undercover_roles ur
    join public.room_players rp on rp.room_id = ur.room_id and rp.user_id = ur.user_id
    where ur.room_id = p_room_id and ur.user_id = p_target_id and not ur.is_eliminated
      and rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds'
  ) then raise exception 'invalid_vote_target'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  insert into public.undercover_votes (room_id, round_number, voter_id, target_id)
  values (p_room_id, v_round, v_user_id, p_target_id)
  on conflict (room_id, round_number, voter_id) do nothing;

  if not found then raise exception 'already_voted'; end if;

  select count(*) into v_votes from public.undercover_votes
  where room_id = p_room_id and round_number = v_round;
  select count(*) into v_active from public.undercover_roles
  where room_id = p_room_id and not is_eliminated;

  update public.game_sessions
  set state = jsonb_set(v_session.state, '{votes_received}', to_jsonb(v_votes), true),
      updated_at = now()
  where room_id = p_room_id;

  return jsonb_build_object('votes_received', v_votes, 'active_players', v_active);
end;
$$;

create or replace function public.resolve_undercover_voting(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_round integer;
  v_active integer;
  v_votes integer;
  v_top_count integer;
  v_top_targets integer;
  v_eliminated_id uuid;
  v_eliminated_name text;
  v_summary jsonb;
  v_undercover_left integer;
  v_civilian_left integer;
  v_winner text;
  v_result jsonb;
  v_next_state jsonb;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found or v_room.game_key <> 'undercover' then raise exception 'undercover_session_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  if v_room.status <> 'playing' then raise exception 'game_not_active'; end if;

  select * into v_session from public.game_sessions where room_id = p_room_id for update;
  if v_session.state ->> 'phase' <> 'voting' then raise exception 'voting_not_open'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  -- Players who have missed the presence timeout leave the active game.
  update public.undercover_roles ur
  set is_eliminated = true
  from public.room_players rp
  where ur.room_id = p_room_id
    and rp.room_id = ur.room_id
    and rp.user_id = ur.user_id
    and not ur.is_eliminated
    and (not rp.is_connected or rp.last_seen_at < now() - interval '60 seconds');

  -- Ignore votes cast by disconnected players or votes targeting them.
  delete from public.undercover_votes v
  where v.room_id = p_room_id and v.round_number = v_round
    and (
      exists (
        select 1 from public.undercover_roles ur
        where ur.room_id = p_room_id and ur.user_id = v.voter_id and ur.is_eliminated
      )
      or exists (
        select 1 from public.undercover_roles ur
        where ur.room_id = p_room_id and ur.user_id = v.target_id and ur.is_eliminated
      )
    );

  select count(*) into v_active
  from public.undercover_roles ur
  join public.room_players rp on rp.room_id = ur.room_id and rp.user_id = ur.user_id
  where ur.room_id = p_room_id and not ur.is_eliminated
    and rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds';

  select count(*) into v_votes from public.undercover_votes
  where room_id = p_room_id and round_number = v_round;

  if v_active <= 1 then
    select count(*) filter (where role_key = 'undercover'),
           count(*) filter (where role_key = 'civilian')
    into v_undercover_left, v_civilian_left
    from public.undercover_roles
    where room_id = p_room_id and not is_eliminated;

    v_winner := case
      when v_undercover_left = 0 then 'civilians'
      when v_undercover_left >= v_civilian_left then 'undercover'
      else 'civilians'
    end;
    v_summary := '[]'::jsonb;
    v_result := jsonb_build_object(
      'round', v_round,
      'tied', false,
      'eliminated_user_id', null,
      'eliminated_name', null,
      'vote_summary', v_summary
    );
    v_next_state := v_session.state || jsonb_build_object(
      'last_result', v_result,
      'winner', v_winner,
      'phase', 'results',
      'round', v_round,
      'votes_received', 0
    );
    update public.game_sessions
    set state = v_next_state, updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return jsonb_build_object('winner', v_winner, 'eliminated_name', null, 'tied', false, 'vote_summary', v_summary);
  end if;

  if v_votes < v_active then raise exception 'votes_incomplete'; end if;

  select max(vote_count) into v_top_count
  from (
    select count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally;

  -- Determine whether the highest vote total is tied.
  select count(*) into v_top_targets
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  where vote_count = v_top_count;

  if v_top_targets = 1 then
    select v.target_id, rp.display_name
    into v_eliminated_id, v_eliminated_name
    from public.undercover_votes v
    join public.room_players rp
      on rp.room_id = v.room_id and rp.user_id = v.target_id
    where v.room_id = p_room_id and v.round_number = v_round
    group by v.target_id, rp.display_name
    having count(*) = v_top_count
    limit 1;

    update public.undercover_roles
    set is_eliminated = true
    where room_id = p_room_id and user_id = v_eliminated_id;
  end if;

  select count(*) into v_undercover_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'undercover' and not is_eliminated;

  select count(*) into v_civilian_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'civilian' and not is_eliminated;

  if v_undercover_left = 0 then
    v_winner := 'civilians';
  elsif v_undercover_left >= v_civilian_left then
    v_winner := 'undercover';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', tally.target_id,
    'display_name', rp.display_name,
    'votes', tally.vote_count
  ) order by tally.vote_count desc, rp.display_name), '[]'::jsonb)
  into v_summary
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  join public.room_players rp
    on rp.room_id = p_room_id and rp.user_id = tally.target_id;

  v_result := jsonb_build_object(
    'round', v_round,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'eliminated_user_id', v_eliminated_id,
    'eliminated_name', v_eliminated_name,
    'vote_summary', v_summary
  );

  v_next_state := v_session.state || jsonb_build_object(
    'last_result', v_result,
    'winner', v_winner,
    'phase', case when v_winner is null then 'describing' else 'results' end,
    'round', case when v_winner is null then v_round + 1 else v_round end,
    'votes_received', 0
  );

  update public.game_sessions
  set state = v_next_state,
      current_round = case when v_winner is null then v_round + 1 else v_round end,
      updated_at = now()
  where room_id = p_room_id;

  if v_winner is not null then
    update public.rooms set status = 'finished' where id = p_room_id;
  end if;

  return jsonb_build_object(
    'winner', v_winner,
    'eliminated_name', v_eliminated_name,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'vote_summary', v_summary
  );
end;
$$;

revoke all on function public.get_my_undercover_card(uuid) from public;
revoke all on function public.submit_undercover_vote(uuid, uuid) from public;
revoke all on function public.resolve_undercover_voting(uuid) from public;
grant execute on function public.get_my_undercover_card(uuid) to authenticated;
grant execute on function public.submit_undercover_vote(uuid, uuid) to authenticated;
grant execute on function public.resolve_undercover_voting(uuid) to authenticated;



-- ============================================================================
-- supabase/migrations/0008_charades_disconnect_handling.sql
-- ============================================================================

-- Skip disconnected players in Anlat Bakalım and finish based on active players.
create or replace function public.get_my_charades_state(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  r public.rooms%rowtype;
  me uuid:=auth.uid();
  players jsonb;
  scores jsonb;
  card jsonb:='null'::jsonb;
begin
  if me is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into r from public.rooms where id=p_room_id;
  if not found or r.game_key<>'charades' then raise exception 'charades_session_not_found'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades';
  if not found then raise exception 'charades_session_not_found'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',rp.user_id,'display_name',rp.display_name,
    'team',case when array_position(array(select jsonb_array_elements_text(s.state->'player_order')),rp.user_id::text)%2=1 then 1 else 2 end,
    'is_connected',(rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds')
  ) order by rp.joined_at),'[]'::jsonb)
  into players from public.room_players rp where rp.room_id=p_room_id;
  select coalesce(jsonb_agg(jsonb_build_object('team',team,'score',score) order by team),'[]'::jsonb)
  into scores from public.charades_scores where room_id=p_room_id;
  if s.state->>'current_player_id'=me::text then
    select jsonb_build_object('target_word',target_word,'forbidden_words',to_jsonb(forbidden_words),'category',category)
    into card from public.charades_private_cards where room_id=p_room_id and user_id=me;
  end if;
  return jsonb_build_object(
    'my_user_id',me,'current_player_id',s.state->>'current_player_id',
    'current_team',(s.state->>'current_team')::integer,
    'phase',s.state->>'phase','turn_ends_at',s.state->>'turn_ends_at','turn_started_at',s.state->>'turn_started_at',
    'turn_seconds',s.state->>'turn_seconds','round_number',s.state->>'round_number',
    'correct_count',s.state->>'correct_count','players',players,'scores',scores,'my_card',card
  );
end; $$;

create or replace function public.finish_charades_turn(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  ids text[];
  idx integer;
  next_id uuid;
  next_team integer;
  c public.charades_deck%rowtype;
  next_turn_count integer;
  active_count integer;
  max_turns integer;
  step_no integer;
  player_total integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  if not exists(select 1 from public.rooms where id=p_room_id and host_id=auth.uid()) then raise exception 'host_only'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades' for update;
  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase'='finished' then raise exception 'game_already_finished'; end if;

  ids:=array(select jsonb_array_elements_text(s.state->'player_order'));
  player_total:=coalesce(array_length(ids,1),0);
  if player_total=0 then raise exception 'charades_player_order_empty'; end if;

  select count(*) into active_count
  from public.room_players rp
  where rp.room_id=p_room_id
    and rp.user_id::text = any(ids)
    and rp.is_connected
    and rp.last_seen_at >= now() - interval '60 seconds';

  max_turns:=active_count*2;
  next_turn_count:=coalesce((s.state->>'turn_count')::integer,0)+1;

  if active_count<2 or next_turn_count>=max_turns then
    update public.game_sessions
      set state=state||jsonb_build_object(
        'phase','finished','turn_count',next_turn_count,
        'max_turns',max_turns,'turn_ends_at',now()
      ),
          updated_at=now()
      where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  idx:=coalesce((s.state->>'turn_index')::integer,0);
  next_id:=null;
  for step_no in 1..player_total loop
    idx:=(idx+1)%player_total;
    next_id:=ids[idx+1]::uuid;
    exit when exists(
      select 1 from public.room_players rp
      where rp.room_id=p_room_id and rp.user_id=next_id
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
    );
    next_id:=null;
  end loop;

  if next_id is null then
    update public.game_sessions
      set state=state||jsonb_build_object(
        'phase','finished','turn_count',next_turn_count,
        'max_turns',max_turns,'turn_ends_at',now()
      ),
          updated_at=now()
      where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  next_team:=case when (idx%2)=0 then 1 else 2 end;
  select * into c from public.charades_deck order by random() limit 1;
  insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category)
  values(p_room_id,next_id,c.target_word,c.forbidden_words,c.category)
  on conflict(room_id,user_id) do update set target_word=excluded.target_word,forbidden_words=excluded.forbidden_words,category=excluded.category,updated_at=now();
  update public.game_sessions set state=state||jsonb_build_object(
    'turn_index',idx,'current_player_id',next_id,'current_team',next_team,
    'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds',
    'turn_count',next_turn_count,'max_turns',max_turns,
    'round_number',(s.state->>'round_number')::integer+1,'correct_count',0
  ),current_round=idx+1,updated_at=now() where room_id=p_room_id;
end; $$;

revoke all on function public.get_my_charades_state(uuid) from public;
revoke all on function public.finish_charades_turn(uuid) from public;
grant execute on function public.get_my_charades_state(uuid) to authenticated;
grant execute on function public.finish_charades_turn(uuid) to authenticated;



-- ============================================================================
-- supabase/migrations/0009_charades_client_recovery.sql
-- ============================================================================

-- Allow any connected room client to recover an expired Anlat Bakalım turn.
-- The host retains manual turn control; non-host calls are accepted only after
-- the deadline or when the current player has become stale/disconnected.
create or replace function public.finish_charades_turn(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  ids text[];
  idx integer;
  next_id uuid;
  next_team integer;
  c public.charades_deck%rowtype;
  next_turn_count integer;
  active_count integer;
  max_turns integer;
  step_no integer;
  player_total integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades' for update;
  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase'='finished' then raise exception 'game_already_finished'; end if;

  -- The host may end a turn manually. Any room member may recover an
  -- expired turn or skip a player whose heartbeat has gone stale.
  if not exists(select 1 from public.rooms where id=p_room_id and host_id=auth.uid())
     and (s.state->>'turn_ends_at')::timestamptz > now()
     and exists(
       select 1 from public.room_players rp
       where rp.room_id=p_room_id
         and rp.user_id=(s.state->>'current_player_id')::uuid
         and rp.is_connected
         and rp.last_seen_at >= now() - interval '60 seconds'
     ) then
    raise exception 'turn_not_advanceable';
  end if;

  ids:=array(select jsonb_array_elements_text(s.state->'player_order'));
  player_total:=coalesce(array_length(ids,1),0);
  if player_total=0 then raise exception 'charades_player_order_empty'; end if;

  select count(*) into active_count
  from public.room_players rp
  where rp.room_id=p_room_id
    and rp.user_id::text = any(ids)
    and rp.is_connected
    and rp.last_seen_at >= now() - interval '60 seconds';

  max_turns:=active_count*2;
  next_turn_count:=coalesce((s.state->>'turn_count')::integer,0)+1;

  if active_count<2 or next_turn_count>=max_turns then
    update public.game_sessions
      set state=state||jsonb_build_object(
        'phase','finished','turn_count',next_turn_count,
        'max_turns',max_turns,'turn_ends_at',now()
      ),
          updated_at=now()
      where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  idx:=coalesce((s.state->>'turn_index')::integer,0);
  next_id:=null;
  for step_no in 1..player_total loop
    idx:=(idx+1)%player_total;
    next_id:=ids[idx+1]::uuid;
    exit when exists(
      select 1 from public.room_players rp
      where rp.room_id=p_room_id and rp.user_id=next_id
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
    );
    next_id:=null;
  end loop;

  if next_id is null then
    update public.game_sessions
      set state=state||jsonb_build_object(
        'phase','finished','turn_count',next_turn_count,
        'max_turns',max_turns,'turn_ends_at',now()
      ),
          updated_at=now()
      where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  next_team:=case when (idx%2)=0 then 1 else 2 end;
  select * into c from public.charades_deck order by random() limit 1;
  insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category)
  values(p_room_id,next_id,c.target_word,c.forbidden_words,c.category)
  on conflict(room_id,user_id) do update set target_word=excluded.target_word,forbidden_words=excluded.forbidden_words,category=excluded.category,updated_at=now();
  update public.game_sessions set state=state||jsonb_build_object(
    'turn_index',idx,'current_player_id',next_id,'current_team',next_team,
    'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds',
    'turn_count',next_turn_count,'max_turns',max_turns,
    'round_number',(s.state->>'round_number')::integer+1,'correct_count',0
  ),current_round=idx+1,updated_at=now() where room_id=p_room_id;
end; $$;

revoke all on function public.finish_charades_turn(uuid) from public;
grant execute on function public.finish_charades_turn(uuid) to authenticated;



-- ============================================================================
-- supabase/migrations/0010_charades_server_timer.sql
-- ============================================================================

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



-- ============================================================================
-- supabase/migrations/0011_quiz_server_timer.sql
-- ============================================================================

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



-- ============================================================================
-- supabase/migrations/0012_undercover_host_independent_resolution.sql
-- ============================================================================

-- Remove the host as a single point of failure for Gizli Kimlik voting.
-- The RPC still locks the room/session and refuses incomplete voting rounds.
create or replace function public.resolve_undercover_voting(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_round integer;
  v_active integer;
  v_votes integer;
  v_top_count integer;
  v_top_targets integer;
  v_eliminated_id uuid;
  v_eliminated_name text;
  v_summary jsonb;
  v_undercover_left integer;
  v_civilian_left integer;
  v_winner text;
  v_result jsonb;
  v_next_state jsonb;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found or v_room.game_key <> 'undercover' then raise exception 'undercover_session_not_found'; end if;
  -- Any room member may resolve after all active votes are submitted.
  if v_room.status <> 'playing' then raise exception 'game_not_active'; end if;

  select * into v_session from public.game_sessions where room_id = p_room_id for update;
  if v_session.state ->> 'phase' <> 'voting' then raise exception 'voting_not_open'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  -- Players who have missed the presence timeout leave the active game.
  update public.undercover_roles ur
  set is_eliminated = true
  from public.room_players rp
  where ur.room_id = p_room_id
    and rp.room_id = ur.room_id
    and rp.user_id = ur.user_id
    and not ur.is_eliminated
    and (not rp.is_connected or rp.last_seen_at < now() - interval '60 seconds');

  -- Ignore votes cast by disconnected players or votes targeting them.
  delete from public.undercover_votes v
  where v.room_id = p_room_id and v.round_number = v_round
    and (
      exists (
        select 1 from public.undercover_roles ur
        where ur.room_id = p_room_id and ur.user_id = v.voter_id and ur.is_eliminated
      )
      or exists (
        select 1 from public.undercover_roles ur
        where ur.room_id = p_room_id and ur.user_id = v.target_id and ur.is_eliminated
      )
    );

  select count(*) into v_active
  from public.undercover_roles ur
  join public.room_players rp on rp.room_id = ur.room_id and rp.user_id = ur.user_id
  where ur.room_id = p_room_id and not ur.is_eliminated
    and rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds';

  select count(*) into v_votes from public.undercover_votes
  where room_id = p_room_id and round_number = v_round;

  if v_active <= 1 then
    select count(*) filter (where role_key = 'undercover'),
           count(*) filter (where role_key = 'civilian')
    into v_undercover_left, v_civilian_left
    from public.undercover_roles
    where room_id = p_room_id and not is_eliminated;

    v_winner := case
      when v_undercover_left = 0 then 'civilians'
      when v_undercover_left >= v_civilian_left then 'undercover'
      else 'civilians'
    end;
    v_summary := '[]'::jsonb;
    v_result := jsonb_build_object(
      'round', v_round,
      'tied', false,
      'eliminated_user_id', null,
      'eliminated_name', null,
      'vote_summary', v_summary
    );
    v_next_state := v_session.state || jsonb_build_object(
      'last_result', v_result,
      'winner', v_winner,
      'phase', 'results',
      'round', v_round,
      'votes_received', 0
    );
    update public.game_sessions
    set state = v_next_state, updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return jsonb_build_object('winner', v_winner, 'eliminated_name', null, 'tied', false, 'vote_summary', v_summary);
  end if;

  if v_votes < v_active then raise exception 'votes_incomplete'; end if;

  select max(vote_count) into v_top_count
  from (
    select count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally;

  -- Determine whether the highest vote total is tied.
  select count(*) into v_top_targets
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  where vote_count = v_top_count;

  if v_top_targets = 1 then
    select v.target_id, rp.display_name
    into v_eliminated_id, v_eliminated_name
    from public.undercover_votes v
    join public.room_players rp
      on rp.room_id = v.room_id and rp.user_id = v.target_id
    where v.room_id = p_room_id and v.round_number = v_round
    group by v.target_id, rp.display_name
    having count(*) = v_top_count
    limit 1;

    update public.undercover_roles
    set is_eliminated = true
    where room_id = p_room_id and user_id = v_eliminated_id;
  end if;

  select count(*) into v_undercover_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'undercover' and not is_eliminated;

  select count(*) into v_civilian_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'civilian' and not is_eliminated;

  if v_undercover_left = 0 then
    v_winner := 'civilians';
  elsif v_undercover_left >= v_civilian_left then
    v_winner := 'undercover';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', tally.target_id,
    'display_name', rp.display_name,
    'votes', tally.vote_count
  ) order by tally.vote_count desc, rp.display_name), '[]'::jsonb)
  into v_summary
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  join public.room_players rp
    on rp.room_id = p_room_id and rp.user_id = tally.target_id;

  v_result := jsonb_build_object(
    'round', v_round,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'eliminated_user_id', v_eliminated_id,
    'eliminated_name', v_eliminated_name,
    'vote_summary', v_summary
  );

  v_next_state := v_session.state || jsonb_build_object(
    'last_result', v_result,
    'winner', v_winner,
    'phase', case when v_winner is null then 'describing' else 'results' end,
    'round', case when v_winner is null then v_round + 1 else v_round end,
    'votes_received', 0
  );

  update public.game_sessions
  set state = v_next_state,
      current_round = case when v_winner is null then v_round + 1 else v_round end,
      updated_at = now()
  where room_id = p_room_id;

  if v_winner is not null then
    update public.rooms set status = 'finished' where id = p_room_id;
  end if;

  return jsonb_build_object(
    'winner', v_winner,
    'eliminated_name', v_eliminated_name,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'vote_summary', v_summary
  );
end;
$$;

revoke all on function public.resolve_undercover_voting(uuid) from public;
grant execute on function public.resolve_undercover_voting(uuid) to authenticated;



-- ============================================================================
-- supabase/migrations/0013_rejoin_existing_room.sql
-- ============================================================================

-- Allow an existing player to rejoin the same room after a temporary disconnect
-- or app restart. New players may still join only while the room is waiting.
create or replace function public.join_room(
  p_code text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_count integer;
  v_is_existing_member boolean;
begin
  if v_user_id is null then
    raise exception 'authentication_required';
  end if;
  if char_length(trim(p_display_name)) < 1 or char_length(trim(p_display_name)) > 16 then
    raise exception 'invalid_display_name';
  end if;

  -- Lock the room while checking membership/capacity to avoid concurrent joins
  -- exceeding the player limit.
  select * into v_room
  from public.rooms
  where code = upper(trim(p_code))
    and expires_at > now()
    and status in ('waiting', 'playing', 'finished')
  for update;

  if not found then
    raise exception 'room_not_found_or_closed';
  end if;

  select exists (
    select 1 from public.room_players
    where room_id = v_room.id and user_id = v_user_id
  ) into v_is_existing_member;

  if v_is_existing_member then
    -- The same authenticated player is returning to an existing room.
    update public.room_players
    set display_name = trim(p_display_name),
        is_connected = true,
        last_seen_at = now()
    where room_id = v_room.id and user_id = v_user_id;

    return v_room.id;
  end if;

  -- Do not let an unknown player enter a game that has already started.
  if v_room.status <> 'waiting' then
    raise exception 'room_not_found_or_closed';
  end if;

  select count(*) into v_count
  from public.room_players
  where room_id = v_room.id;

  if v_count >= v_room.max_players then
    raise exception 'room_is_full';
  end if;

  insert into public.room_players (room_id, user_id, display_name)
  values (v_room.id, v_user_id, trim(p_display_name));

  return v_room.id;
end;
$$;

revoke all on function public.join_room(text, text) from public;
grant execute on function public.join_room(text, text) to authenticated;



-- ============================================================================
-- supabase/migrations/0014_charades_wrong_answer_penalty.sql
-- ============================================================================

-- Add a server-validated -1 penalty action for Anlat Bakalım.
create or replace function public.charades_card_action(p_room_id uuid,p_action text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  c public.charades_deck%rowtype;
  team_no integer;
  score_now integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;
  if p_action not in ('correct','skip','wrong') then
    raise exception 'invalid_action';
  end if;

  select * into s
  from public.game_sessions
  where room_id=p_room_id and game_key='charades'
  for update;

  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
  if s.state->>'current_player_id'<>auth.uid()::text then raise exception 'not_your_turn'; end if;
  if now()>(s.state->>'turn_ends_at')::timestamptz then raise exception 'turn_expired'; end if;

  team_no:=(s.state->>'current_team')::integer;

  if p_action='correct' then
    update public.charades_scores
    set score=score+1
    where room_id=p_room_id and team=team_no;

    update public.game_sessions
    set state=jsonb_set(
      state,'{correct_count}',
      to_jsonb(coalesce((state->>'correct_count')::integer,0)+1),true
    ),updated_at=now()
    where room_id=p_room_id;
  elsif p_action='wrong' then
    -- A penalty cannot push a team's score below zero.
    update public.charades_scores
    set score=greatest(score-1,0)
    where room_id=p_room_id and team=team_no;
  end if;

  -- Every action consumes the current card and deals a fresh one.
  select * into c from public.charades_deck order by random() limit 1;
  update public.charades_private_cards
  set target_word=c.target_word,
      forbidden_words=c.forbidden_words,
      category=c.category,
      updated_at=now()
  where room_id=p_room_id and user_id=auth.uid();

  select score into score_now
  from public.charades_scores
  where room_id=p_room_id and team=team_no;

  return jsonb_build_object('team_score',score_now,'action',p_action);
end;
$$;

revoke all on function public.charades_card_action(uuid,text) from public, anon;
grant execute on function public.charades_card_action(uuid,text) to authenticated;



-- ============================================================================
-- supabase/migrations/0015_charades_score_realtime.sql
-- ============================================================================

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



-- ============================================================================
-- supabase/migrations/0016_charades_1000_cards_difficulty.sql
-- ============================================================================

-- ODA Charades: 1,000 distinct prompt cards, difficulty filters, no repeats in one game.
alter table public.charades_deck add column if not exists difficulty text not null default 'easy' check (difficulty in ('easy','medium','hard'));
alter table public.charades_deck add column if not exists source_key text;
create unique index if not exists charades_deck_source_key_uidx on public.charades_deck(source_key) where source_key is not null;
create unique index if not exists charades_deck_target_unique on public.charades_deck(category, target_word);
with nouns(id,category,noun) as (values (1,'Günlük Hayat','Diş fırçası'),
(2,'Günlük Hayat','Çamaşır makinesi'),
(3,'Günlük Hayat','Buzdolabı'),
(4,'Günlük Hayat','Asansör'),
(5,'Günlük Hayat','Ütü'),
(6,'Günlük Hayat','Elektrik süpürgesi'),
(7,'Günlük Hayat','Anahtar'),
(8,'Günlük Hayat','Şemsiye'),
(9,'Günlük Hayat','Valiz'),
(10,'Günlük Hayat','Alarm'),
(11,'Yiyecek','Lahmacun'),
(12,'Yiyecek','Karpuz'),
(13,'Yiyecek','Baklava'),
(14,'Yiyecek','Hamburger'),
(15,'Yiyecek','Makarna'),
(16,'Yiyecek','Turşu'),
(17,'Yiyecek','Dondurma'),
(18,'Yiyecek','Patlamış mısır'),
(19,'Yiyecek','Menemen'),
(20,'Yiyecek','Simit'),
(21,'Hayvan','Zürafa'),
(22,'Hayvan','Penguen'),
(23,'Hayvan','Ahtapot'),
(24,'Hayvan','Bukalemun'),
(25,'Hayvan','Kirpi'),
(26,'Hayvan','Timsah'),
(27,'Hayvan','Deve'),
(28,'Hayvan','Flamingo'),
(29,'Hayvan','Yarasa'),
(30,'Hayvan','Sincap'),
(31,'Meslek','Astronot'),
(32,'Meslek','İtfaiyeci'),
(33,'Meslek','Aşçı'),
(34,'Meslek','Pilot'),
(35,'Meslek','Dedektif'),
(36,'Meslek','Veteriner'),
(37,'Meslek','Arkeolog'),
(38,'Meslek','Terzi'),
(39,'Meslek','Berber'),
(40,'Meslek','Fotoğrafçı'),
(41,'Teknoloji','Klavye'),
(42,'Teknoloji','Drone'),
(43,'Teknoloji','Robot'),
(44,'Teknoloji','Uydu'),
(45,'Teknoloji','Yazıcı'),
(46,'Teknoloji','Kulaklık'),
(47,'Teknoloji','Mikroskop'),
(48,'Teknoloji','Joystick'),
(49,'Teknoloji','Projektör'),
(50,'Teknoloji','Teleskop'),
(51,'Spor','Basketbol'),
(52,'Spor','Kayak'),
(53,'Spor','Maraton'),
(54,'Spor','Tenis raketi'),
(55,'Spor','Dalış tüpü'),
(56,'Spor','Bisiklet'),
(57,'Spor','Kale direği'),
(58,'Spor','Boks eldiveni'),
(59,'Spor','Paten'),
(60,'Spor','Sörf tahtası'),
(61,'Doğa','Gökkuşağı'),
(62,'Doğa','Volkan'),
(63,'Doğa','Şelale'),
(64,'Doğa','Deprem'),
(65,'Doğa','Çığ'),
(66,'Doğa','Kutup ışıkları'),
(67,'Doğa','Mağara'),
(68,'Doğa','Kasırga'),
(69,'Doğa','Çöl'),
(70,'Doğa','Buzul'),
(71,'Ulaşım','Denizaltı'),
(72,'Ulaşım','Tramvay'),
(73,'Ulaşım','Helikopter'),
(74,'Ulaşım','Balon'),
(75,'Ulaşım','Feribot'),
(76,'Ulaşım','Motosiklet'),
(77,'Ulaşım','Traktör'),
(78,'Ulaşım','Karavan'),
(79,'Ulaşım','Teleferik'),
(80,'Ulaşım','Roket'),
(81,'Film ve Eğlence','Korsan'),
(82,'Film ve Eğlence','Sihirbaz'),
(83,'Film ve Eğlence','Palyaço'),
(84,'Film ve Eğlence','Prenses'),
(85,'Film ve Eğlence','Ejderha'),
(86,'Film ve Eğlence','Süper kahraman'),
(87,'Film ve Eğlence','Uzaylı'),
(88,'Film ve Eğlence','Kukla'),
(89,'Film ve Eğlence','Hayalet'),
(90,'Film ve Eğlence','Canavar'),
(91,'Ev ve Eşya','Abajur'),
(92,'Ev ve Eşya','Koltuk'),
(93,'Ev ve Eşya','Halı'),
(94,'Ev ve Eşya','Vazo'),
(95,'Ev ve Eşya','Çalar saat'),
(96,'Ev ve Eşya','Dikiş makinesi'),
(97,'Ev ve Eşya','Merdiven'),
(98,'Ev ve Eşya','Çekmece'),
(99,'Ev ve Eşya','Mum'),
(100,'Ev ve Eşya','Ayna')),
adjectives(idx,adjective,difficulty) as (values (1,'Küçük','easy'),(2,'Dev','easy'),(3,'Eski','easy'),(4,'Yeni','easy'),(5,'Gizemli','medium'),(6,'Tuhaf','medium'),(7,'Sessiz','medium'),(8,'Hızlı','hard'),(9,'Renkli','hard'),(10,'Uçan','hard'))
insert into public.charades_deck(category,target_word,forbidden_words,difficulty,source_key)
select n.category,a.adjective||' '||n.noun,array[n.noun,a.adjective,n.category],a.difficulty,'oda1000:'||n.id||':'||a.idx
from nouns n cross join adjectives a on conflict do nothing;

drop function if exists public.start_charades_game(uuid);
create or replace function public.start_charades_game(p_room_id uuid,p_difficulty text default 'mixed')
returns void language plpgsql security definer set search_path = '' as $$
declare r public.rooms%rowtype; ids uuid[]; n integer; first_id uuid; c public.charades_deck%rowtype;
begin
 if auth.uid() is null then raise exception 'authentication_required'; end if;
 if p_difficulty not in ('mixed','easy','medium','hard') then raise exception 'invalid_difficulty'; end if;
 select * into r from public.rooms where id=p_room_id for update;
 if not found then raise exception 'room_not_found'; end if;
 if r.host_id<>auth.uid() then raise exception 'host_only'; end if;
 if r.game_key<>'charades' then raise exception 'wrong_game'; end if;
 if r.status<>'waiting' then raise exception 'room_not_waiting'; end if;
 select array_agg(user_id order by joined_at),count(*) into ids,n from public.room_players where room_id=p_room_id;
 if n<2 then raise exception 'need_two_players'; end if;
 select * into c from public.charades_deck where p_difficulty='mixed' or difficulty=p_difficulty order by random() limit 1;
 if c.id is null then raise exception 'charades_deck_empty'; end if;
 first_id:=ids[1];
 delete from public.charades_private_cards where room_id=p_room_id;
 delete from public.charades_scores where room_id=p_room_id;
 insert into public.charades_scores(room_id,team,score) values(p_room_id,1,0),(p_room_id,2,0);
 insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category) values(p_room_id,first_id,c.target_word,c.forbidden_words,c.category);
 insert into public.game_sessions(room_id,game_key,state,current_round,started_at)
 values(p_room_id,'charades',jsonb_build_object('player_order',to_jsonb(ids),'turn_index',0,'current_player_id',first_id,'current_team',1,'turn_seconds',60,'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds','round_number',1,'turn_count',0,'max_turns',n*2,'phase','playing','correct_count',0,'difficulty',p_difficulty,'used_card_ids',jsonb_build_array(c.id)),1,now())
 on conflict(room_id) do update set game_key='charades',state=excluded.state,current_round=1,started_at=now(),updated_at=now();
 update public.rooms set status='playing' where id=p_room_id;
end; $$;

create or replace function public.charades_card_action(p_room_id uuid,p_action text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.game_sessions%rowtype; c public.charades_deck%rowtype; team_no integer; score_now integer; used_ids bigint[];
begin
 if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
 if p_action not in ('correct','skip','wrong') then raise exception 'invalid_action'; end if;
 select * into s from public.game_sessions where room_id=p_room_id and game_key='charades' for update;
 if not found then raise exception 'charades_session_not_found'; end if;
 if s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
 if s.state->>'current_player_id'<>auth.uid()::text then raise exception 'not_your_turn'; end if;
 if now()>(s.state->>'turn_ends_at')::timestamptz then raise exception 'turn_expired'; end if;
 team_no:=(s.state->>'current_team')::integer;
 if p_action='correct' then
   update public.charades_scores set score=score+1 where room_id=p_room_id and team=team_no;
   update public.game_sessions set state=jsonb_set(state,'{correct_count}',to_jsonb(coalesce((state->>'correct_count')::integer,0)+1),true),updated_at=now() where room_id=p_room_id;
 elsif p_action='wrong' then
   update public.charades_scores set score=greatest(score-1,0) where room_id=p_room_id and team=team_no;
 end if;
 used_ids:=array(select jsonb_array_elements_text(coalesce(s.state->'used_card_ids','[]'::jsonb))::bigint);
 select * into c from public.charades_deck d where (s.state->>'difficulty'='mixed' or d.difficulty=s.state->>'difficulty') and not(d.id=any(used_ids)) order by random() limit 1;
 if c.id is null then raise exception 'charades_deck_exhausted'; end if;
 update public.charades_private_cards set target_word=c.target_word,forbidden_words=c.forbidden_words,category=c.category,updated_at=now() where room_id=p_room_id and user_id=auth.uid();
 update public.game_sessions set state=jsonb_set(state,'{used_card_ids}',coalesce(state->'used_card_ids','[]'::jsonb)||to_jsonb(c.id),true),updated_at=now() where room_id=p_room_id;
 select score into score_now from public.charades_scores where room_id=p_room_id and team=team_no;
 return jsonb_build_object('team_score',score_now,'action',p_action);
end; $$;

revoke all on function public.start_charades_game(uuid,text) from public,anon;
grant execute on function public.start_charades_game(uuid,text) to authenticated;
revoke all on function public.charades_card_action(uuid,text) from public,anon;
grant execute on function public.charades_card_action(uuid,text) to authenticated;



-- ============================================================================
-- supabase/migrations/0017_charades_no_repeat_turn_advance.sql
-- ============================================================================

-- Keep no-repeat card selection consistent for manual, expired and disconnected-player turn changes.
create or replace function public.advance_charades_turn_internal(p_room_id uuid, p_require_due boolean default false)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.game_sessions%rowtype;
  ids text[];
  idx integer;
  next_id uuid;
  next_team integer;
  c public.charades_deck%rowtype;
  next_turn_count integer;
  active_count integer;
  max_turns integer;
  step_no integer;
  player_total integer;
  used_ids bigint[];
  selected_difficulty text;
begin
  select * into s
  from public.game_sessions
  where room_id = p_room_id and game_key = 'charades'
  for update;

  if not found or s.state->>'phase' = 'finished' then
    return false;
  end if;

  if p_require_due
     and (s.state->>'turn_ends_at')::timestamptz > now()
     and exists (
       select 1 from public.room_players rp
       where rp.room_id = p_room_id
         and rp.user_id = (s.state->>'current_player_id')::uuid
         and rp.is_connected
         and rp.last_seen_at >= now() - interval '60 seconds'
     ) then
    return false;
  end if;

  ids := array(select jsonb_array_elements_text(s.state->'player_order'));
  player_total := coalesce(array_length(ids, 1), 0);

  select count(*) into active_count
  from public.room_players rp
  where rp.room_id = p_room_id
    and rp.user_id::text = any(ids)
    and rp.is_connected
    and rp.last_seen_at >= now() - interval '60 seconds';

  max_turns := active_count * 2;
  next_turn_count := coalesce((s.state->>'turn_count')::integer, 0) + 1;

  if player_total = 0 or active_count < 2 or next_turn_count >= max_turns then
    update public.game_sessions
    set state = state || jsonb_build_object(
      'phase','finished','turn_count',next_turn_count,
      'max_turns',max_turns,'turn_ends_at',now()
    ), updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return true;
  end if;

  idx := coalesce((s.state->>'turn_index')::integer, 0);
  next_id := null;
  for step_no in 1..player_total loop
    idx := (idx + 1) % player_total;
    next_id := ids[idx + 1]::uuid;
    exit when exists (
      select 1 from public.room_players rp
      where rp.room_id = p_room_id and rp.user_id = next_id
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
    );
    next_id := null;
  end loop;

  if next_id is null then
    update public.game_sessions
    set state = state || jsonb_build_object(
      'phase','finished','turn_count',next_turn_count,
      'max_turns',max_turns,'turn_ends_at',now()
    ), updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return true;
  end if;

  used_ids := array(
    select jsonb_array_elements_text(coalesce(s.state->'used_card_ids','[]'::jsonb))::bigint
  );
  selected_difficulty := coalesce(s.state->>'difficulty','mixed');

  select * into c
  from public.charades_deck d
  where (selected_difficulty = 'mixed' or d.difficulty = selected_difficulty)
    and not (d.id = any(used_ids))
  order by random()
  limit 1;

  if c.id is null then
    raise exception 'charades_deck_exhausted';
  end if;

  next_team := case when (idx % 2) = 0 then 1 else 2 end;

  insert into public.charades_private_cards(
    room_id,user_id,target_word,forbidden_words,category
  ) values (
    p_room_id,next_id,c.target_word,c.forbidden_words,c.category
  )
  on conflict (room_id,user_id) do update
  set target_word = excluded.target_word,
      forbidden_words = excluded.forbidden_words,
      category = excluded.category,
      updated_at = now();

  update public.game_sessions
  set state = state || jsonb_build_object(
    'turn_index',idx,
    'current_player_id',next_id,
    'current_team',next_team,
    'turn_started_at',now(),
    'turn_ends_at',now() + interval '60 seconds',
    'turn_count',next_turn_count,
    'max_turns',max_turns,
    'round_number',coalesce((s.state->>'round_number')::integer,0) + 1,
    'correct_count',0,
    'used_card_ids',coalesce(s.state->'used_card_ids','[]'::jsonb) || to_jsonb(c.id)
  ), current_round = idx + 1, updated_at = now()
  where room_id = p_room_id;

  return true;
end;
$$;

create or replace function public.finish_charades_turn(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.game_sessions%rowtype;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into s
  from public.game_sessions
  where room_id = p_room_id and game_key = 'charades';

  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase' = 'finished' then raise exception 'game_already_finished'; end if;

  if not exists (
    select 1 from public.rooms
    where id = p_room_id and host_id = auth.uid()
  ) and (s.state->>'turn_ends_at')::timestamptz > now()
    and exists (
      select 1 from public.room_players rp
      where rp.room_id = p_room_id
        and rp.user_id = (s.state->>'current_player_id')::uuid
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
    ) then
    raise exception 'turn_not_advanceable';
  end if;

  perform public.advance_charades_turn_internal(p_room_id);
end;
$$;

create or replace function public.advance_expired_charades_turns()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  session_row record;
  processed integer := 0;
begin
  for session_row in
    select gs.room_id
    from public.game_sessions gs
    where gs.game_key = 'charades'
      and gs.state->>'phase' = 'playing'
      and (
        (gs.state->>'turn_ends_at')::timestamptz <= now()
        or not exists (
          select 1 from public.room_players rp
          where rp.room_id = gs.room_id
            and rp.user_id = (gs.state->>'current_player_id')::uuid
            and rp.is_connected
            and rp.last_seen_at >= now() - interval '60 seconds'
        )
      )
    order by (gs.state->>'turn_ends_at')::timestamptz
    limit 100
  loop
    if public.advance_charades_turn_internal(session_row.room_id, true) then
      processed := processed + 1;
    end if;
  end loop;
  return processed;
end;
$$;

revoke all on function public.advance_charades_turn_internal(uuid, boolean) from public, anon, authenticated;
revoke all on function public.finish_charades_turn(uuid) from public, anon;
grant execute on function public.finish_charades_turn(uuid) to authenticated;
revoke all on function public.advance_expired_charades_turns() from public, anon, authenticated;



-- ============================================================================
-- supabase/migrations/0020_remove_nargile_game.sql
-- ============================================================================

-- Remove the abandoned Nargile Atolyesi feature from the live database.
-- Historical migrations 0018/0019 remain in the repository for migration history;
-- this migration reverses their schema changes for existing installations.

delete from public.rooms where game_key = 'nargile_race';

drop function if exists public.get_nargile_race_state(uuid);
drop function if exists public.submit_nargile_race_step(uuid, integer);
drop function if exists public.start_nargile_race(uuid);
drop table if exists public.nargile_race_attempts cascade;

alter table public.rooms drop constraint if exists rooms_game_key_check;
alter table public.rooms add constraint rooms_game_key_check
  check (game_key in ('quick_quiz', 'undercover', 'charades'));

alter table public.game_sessions drop constraint if exists game_sessions_game_key_check;
alter table public.game_sessions add constraint game_sessions_game_key_check
  check (game_key in ('quick_quiz', 'undercover', 'charades'));

alter table public.rooms drop constraint if exists rooms_max_players_check;
alter table public.rooms add constraint rooms_max_players_check
  check (max_players between 2 and 20);

create or replace function public.create_room(
  p_code text,
  p_game_key text,
  p_max_players integer,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required';
  end if;
  if p_code !~ '^[A-Z0-9]{6}$' then
    raise exception 'invalid_room_code';
  end if;
  if p_game_key not in ('quick_quiz', 'undercover', 'charades') then
    raise exception 'invalid_game';
  end if;
  if p_max_players < 2 or p_max_players > 20 then
    raise exception 'invalid_player_limit';
  end if;
  if char_length(trim(p_display_name)) < 1 or char_length(trim(p_display_name)) > 16 then
    raise exception 'invalid_display_name';
  end if;

  insert into public.rooms (code, host_id, game_key, max_players)
  values (p_code, v_user_id, p_game_key, p_max_players)
  returning id into v_room_id;

  insert into public.room_players (room_id, user_id, display_name, is_host)
  values (v_room_id, v_user_id, trim(p_display_name), true);

  return v_room_id;
end;
$$;

revoke all on function public.create_room(text, text, integer, text) from public, anon;
grant execute on function public.create_room(text, text, integer, text) to authenticated;



-- ============================================================================
-- supabase/migrations/0021_quick_quiz_100_general_knowledge.sql
-- ============================================================================

-- Replace the initial 20 Quick Quiz questions with 100 Turkish general knowledge questions.
-- Backward-compatible: preserves old rows via is_active = false so existing quiz_answers FKs remain intact.

alter table public.quiz_questions
  add column if not exists is_active boolean not null default true;

update public.quiz_questions set is_active = false;

insert into public.quiz_questions (category, question, options, correct_index, explanation, is_active) values
('Türkiye', 'Türkiye''nin yüzölçümü bakımından en büyük ili hangisidir?', '["Erzurum", "Ankara", "Sivas", "Konya"]'::jsonb, 3, 'Konya, yaklaşık 40 bin km² yüzölçümüyle Türkiye''nin en büyük ilidir.', true),
('Türkiye', 'Türkiye''nin en büyük gölü hangisidir?', '["Tuz Gölü", "Van Gölü", "Beyşehir Gölü", "Eğirdir Gölü"]'::jsonb, 1, 'Van Gölü, Türkiye''nin en büyük gölü ve dünyanın en büyük sodalı gölüdür.', true),
('Türkiye', 'İstiklal Marşı''nın şairi kimdir?', '["Mehmet Akif Ersoy", "Ziya Gökalp", "Yahya Kemal", "Namık Kemal"]'::jsonb, 0, 'İstiklal Marşı, Mehmet Akif Ersoy tarafından yazılmıştır.', true),
('Türkiye', 'Türkiye''nin en yüksek dağı hangisidir?', '["Kaçkar Dağı", "Erciyes Dağı", "Ağrı Dağı", "Süphan Dağı"]'::jsonb, 2, 'Ağrı Dağı, 5.137 metre yüksekliğiyle Türkiye''nin en yüksek zirvesidir.', true),
('Türkiye', 'Türkiye''nin başkentinin Ankara olduğu yıl hangisidir?', '["1919", "1923", "1920", "1925"]'::jsonb, 1, 'Ankara, 13 Ekim 1923''te Türkiye''nin başkenti ilan edilmiştir.', true),
('Türkiye', 'Pamukkale travertenleri hangi ilimizdedir?', '["Denizli", "Manisa", "Muğla", "Aydın"]'::jsonb, 0, 'Pamukkale travertenleri ve Hierapolis Antik Kenti Denizli''dedir.', true),
('Türkiye', 'Efes Antik Kenti hangi ilimizdedir?', '["Aydın", "Balıkesir", "Muğla", "İzmir"]'::jsonb, 3, 'Efes Antik Kenti, İzmir''in Selçuk ilçesinde yer alır.', true),
('Türkiye', 'Kapadokya''nın peri bacalarıyla ünlü merkezi hangi ildedir?', '["Aksaray", "Niğde", "Nevşehir", "Kayseri"]'::jsonb, 2, 'Kapadokya''nın merkezi Göreme, Ürgüp ve Avanos ile Nevşehir''dedir.', true),
('Türkiye', 'Türkiye''nin en batı ucu hangisidir?', '["Sinop İnceburun", "Anamur Burnu", "Avlaka Burnu", "Bozburun"]'::jsonb, 2, 'Türkiye''nin en batı ucu Gökçeada''daki Avlaka Burnu''dur.', true),
('Türkiye', 'Türkiye''nin plaka kodu 35 olan ili hangisidir?', '["Adana", "İzmir", "Bursa", "Antalya"]'::jsonb, 1, '35 plaka kodu İzmir''e aittir.', true),
('Türkiye', 'Anıtkabir hangi tepede yer almaktadır?', '["Rasattepe", "Dikmen Tepesi", "Çankaya Tepesi", "Etlik Tepesi"]'::jsonb, 0, 'Anıtkabir, Ankara''daki Rasattepe''de inşa edilmiştir.', true),
('Türkiye', 'Türkiye''de ''Yedi Göller Milli Parkı'' hangi ilimizdedir?', '["Bolu", "Karabük", "Bartın", "Düzce"]'::jsonb, 0, 'Yedigöller Milli Parkı, Bolu il sınırları içindedir.', true),
('Tarih', 'İstanbul hangi yılda fethedilmiştir?', '["1461", "1451", "1492", "1453"]'::jsonb, 3, 'İstanbul, 29 Mayıs 1453''te Fatih Sultan Mehmet tarafından fethedilmiştir.', true),
('Tarih', 'Amerika kıtasını 1492''de Avrupa''ya tanıtan denizci kimdir?', '["James Cook", "Kristof Kolomb", "Ferdinand Macellan", "Vasco da Gama"]'::jsonb, 1, 'Kristof Kolomb, 1492''de Atlantik''i geçerek Amerika''ya ulaşmıştır.', true),
('Tarih', 'Tarihteki ilk yazılı barış antlaşması hangisidir?', '["Versay Antlaşması", "Lozan Antlaşması", "Westphalia Antlaşması", "Kadeş Antlaşması"]'::jsonb, 3, 'Hititler ve Mısırlılar arasında imzalanan Kadeş Antlaşması bilinen ilk yazılı barış antlaşmasıdır.', true),
('Tarih', 'Mısır piramitlerinden en büyüğü hangisidir?', '["Mikerinos Piramidi", "Keops Piramidi", "Kefren Piramidi", "Sakkara Piramidi"]'::jsonb, 1, 'Keops (Büyük) Piramidi, Giza''daki en büyük piramittir.', true),
('Tarih', 'Türkiye Cumhuriyeti''nin ilk Cumhurbaşkanı kimdir?', '["İsmet İnönü", "Mustafa Kemal Atatürk", "Celal Bayar", "Kazım Karabekir"]'::jsonb, 1, 'Mustafa Kemal Atatürk, 29 Ekim 1923''te ilk Cumhurbaşkanı seçilmiştir.', true),
('Tarih', 'Berlin Duvarı hangi yılda yıkılmıştır?', '["1985", "1991", "1987", "1989"]'::jsonb, 3, 'Berlin Duvarı, 9 Kasım 1989''da yıkılmıştır.', true),
('Tarih', 'Matbaayı Avrupa''da yaygınlaştıran mucit kimdir?', '["Nikola Tesla", "Thomas Edison", "Leonardo da Vinci", "Johannes Gutenberg"]'::jsonb, 3, 'Johannes Gutenberg, hareketli harfli matbaayı 15. yüzyılda Avrupa''da geliştirdi.', true),
('Tarih', 'Titanik gemisi hangi yılda batmıştır?', '["1916", "1920", "1912", "1908"]'::jsonb, 2, 'RMS Titanik, 15 Nisan 1912''de buzdağına çarparak batmıştır.', true),
('Tarih', 'Dünyanın en eski anıtsal tapınak kompleksi sayılan Göbeklitepe hangi ilimizdedir?', '["Diyarbakır", "Mardin", "Gaziantep", "Şanlıurfa"]'::jsonb, 3, 'Göbeklitepe, Şanlıurfa ilinde yer almaktadır.', true),
('Tarih', 'Osmanlı Devleti''nin ilk başkenti olarak genellikle hangi şehir kabul edilir?', '["İstanbul", "Konya", "Edirne", "Bursa"]'::jsonb, 3, 'Bursa, 1326''da fethedilerek Osmanlı Devleti''nin ilk büyük başkenti olmuştur.', true),
('Tarih', 'Rönesans hareketi hangi ülkede başlamıştır?', '["İngiltere", "Fransa", "İtalya", "Almanya"]'::jsonb, 2, 'Rönesans, 14. yüzyılda İtalya''da başlamıştır.', true),
('Tarih', 'Ay''a ilk ayak basan insan kimdir?', '["Yuri Gagarin", "Neil Armstrong", "Buzz Aldrin", "Michael Collins"]'::jsonb, 1, 'Neil Armstrong, 1969''da Apollo 11 göreviyle Ay''a ilk ayak basan insandır.', true),
('Coğrafya', 'Japonya''nın başkenti hangisidir?', '["Yokohama", "Kyoto", "Osaka", "Tokyo"]'::jsonb, 3, 'Tokyo, Japonya''nın başkentidir.', true),
('Coğrafya', 'Afrika kıtasından geçen ve dünyanın en uzun nehirlerinden biri olan nehir hangisidir?', '["Tuna", "Nil", "Volga", "Fırat"]'::jsonb, 1, 'Nil Nehri, Afrika''nın ve dünyanın en uzun nehirlerinden biridir.', true),
('Coğrafya', 'Eyfel Kulesi hangi şehirde bulunur?', '["Paris", "Londra", "Berlin", "Roma"]'::jsonb, 0, 'Eyfel Kulesi, Fransa''nın başkenti Paris''tedir.', true),
('Coğrafya', 'Avustralya''nın başkenti hangisidir?', '["Melbourne", "Perth", "Canberra", "Sidney"]'::jsonb, 2, 'Birçok kişi Sidney sansa da Avustralya''nın başkenti Canberra''dır.', true),
('Coğrafya', 'Dünyanın en büyük okyanusu hangisidir?', '["Büyük (Pasifik) Okyanus", "Atlas Okyanusu", "Arktik Okyanusu", "Hint Okyanusu"]'::jsonb, 0, 'Pasifik (Büyük) Okyanus, dünya yüzeyinin yaklaşık üçte birini kaplar.', true),
('Coğrafya', 'Kanada''nın başkenti hangisidir?', '["Toronto", "Montreal", "Ottawa", "Vancouver"]'::jsonb, 2, 'Kanada''nın başkenti Ottawa''dır.', true),
('Coğrafya', 'Sahra Çölü hangi kıtada yer alır?', '["Asya", "Güney Amerika", "Avustralya", "Afrika"]'::jsonb, 3, 'Sahra Çölü, Kuzey Afrika''da yer alan dünyanın en büyük sıcak çölüdür.', true),
('Coğrafya', 'Machu Picchu antik kenti hangi ülkededir?', '["Brezilya", "Meksika", "Peru", "Şili"]'::jsonb, 2, 'İnka uygarlığına ait Machu Picchu, Peru''daki And Dağları''ndadır.', true),
('Coğrafya', 'Brezilya''da konuşulan resmi dil hangisidir?', '["İspanyolca", "İtalyanca", "Portekizce", "Fransızca"]'::jsonb, 2, 'Güney Amerika''daki çoğu ülkenin aksine Brezilya''nın resmi dili Portekizce''dir.', true),
('Coğrafya', 'Dünyanın en küçük ülkesi hangisidir?', '["Liechtenstein", "San Marino", "Vatikan", "Monako"]'::jsonb, 2, 'Vatikan, hem yüzölçümü hem nüfus açısından dünyanın en küçük ülkesidir.', true),
('Coğrafya', 'Everest Dağı hangi kıtadadır?', '["Afrika", "Avrupa", "Asya", "Kuzey Amerika"]'::jsonb, 2, 'Everest Dağı, Asya''da Nepal-Çin sınırındaki Himalayalar''dadır.', true),
('Coğrafya', 'Pisa Kulesi hangi ülkededir?', '["İspanya", "Yunanistan", "Fransa", "İtalya"]'::jsonb, 3, 'Eğik duruşuyla ünlü Pisa Kulesi, İtalya''nın Pisa şehrindedir.', true),
('Sinema & Dizi', 'Hababam Sınıfı''nda ''İnek Şaban'' karakterini kim canlandırmıştır?', '["Halit Akçatepe", "Tarık Akan", "Şener Şen", "Kemal Sunal"]'::jsonb, 3, 'İnek Şaban rolüyle hafızalara kazınan usta oyuncu Kemal Sunal''dır.', true),
('Sinema & Dizi', 'Yüzüklerin Efendisi üçlemesinin yönetmeni kimdir?', '["Christopher Nolan", "Peter Jackson", "James Cameron", "Steven Spielberg"]'::jsonb, 1, 'Yüzüklerin Efendisi üçlemesi Peter Jackson tarafından yönetilmiştir.', true),
('Sinema & Dizi', 'Harry Potter''ın okuduğu büyücülük okulunun adı nedir?', '["Durmstrang", "Hogwarts", "Beauxbatons", "Ilvermorny"]'::jsonb, 1, 'Harry Potter ve arkadaşları Hogwarts Cadılık ve Büyücülük Okulu''nda okur.', true),
('Sinema & Dizi', 'Avatar ve Titanik filmlerinin yönetmeni kimdir?', '["Ridley Scott", "James Cameron", "George Lucas", "Martin Scorsese"]'::jsonb, 1, 'Hem Titanik hem de Avatar, James Cameron imzalıdır.', true),
('Sinema & Dizi', 'Breaking Bad dizisindeki kimya öğretmeninin adı nedir?', '["Jesse Pinkman", "Hank Schrader", "Walter White", "Saul Goodman"]'::jsonb, 2, 'Dizinin ana karakteri Walter White''tır (Heisenberg).', true),
('Sinema & Dizi', 'Oscar (Akademi) Ödülleri hangi ülkede verilir?', '["Fransa", "ABD", "İngiltere", "Kanada"]'::jsonb, 1, 'Akademi Ödülleri her yıl ABD''nin Los Angeles şehrinde düzenlenir.', true),
('Sinema & Dizi', 'Star Wars (Yıldız Savaşları) serisinde Luke Skywalker''ın babası kimdir?', '["Obi-Wan Kenobi", "Darth Vader", "Yoda", "Han Solo"]'::jsonb, 1, 'Darth Vader (Anakin Skywalker), Luke''un babasıdır.', true),
('Sinema & Dizi', 'Aslan Kral filmindeki ana karakter yavru aslanın adı nedir?', '["Timon", "Mufasa", "Scar", "Simba"]'::jsonb, 3, 'Aslan Kral''ın başkahramanı Simba''dır.', true),
('Sinema & Dizi', 'SüngerBob KarePantolon''un en yakın arkadaşı hangi deniz canlısıdır?', '["Ariel (Denizkızı)", "Dory (Mavi tang)", "Patrick (Deniz yıldızı)", "Nemo (Palyaço balığı)"]'::jsonb, 2, 'SüngerBob''un en yakın arkadaşı deniz yıldızı Patrick Yıldız''dır.', true),
('Sinema & Dizi', 'La Casa de Papel dizisindeki soygun ekibi üyelerinin takma adları neyle ilgilidir?', '["Hayvanlarla", "Mevsimlerle", "Şehirlerle", "Renklerle"]'::jsonb, 2, 'Ekip üyeleri Tokyo, Berlin, Nairobi, Rio gibi şehir isimlerini kullanır.', true),
('Müzik', 'Eurovision''u 2003 yılında Türkiye''ye kazandıran şarkıcı kimdir?', '["Hadise", "Tarkan", "Şebnem Ferah", "Sertab Erener"]'::jsonb, 3, 'Sertab Erener, ''Everyway That I Can'' şarkısıyla 2003 Eurovision''unu kazandı.', true),
('Müzik', 'Standart bir piyanoda kaç adet tuş bulunur?', '["96", "64", "76", "88"]'::jsonb, 3, 'Standart bir akustik piyanoda 52 beyaz ve 36 siyah olmak üzere 88 tuş vardır.', true),
('Müzik', 'Türk müziğinde ''Megastar'' lakabıyla anılan sanatçı kimdir?', '["Mustafa Sandal", "Tarkan", "Murat Boz", "Kenan Doğulu"]'::jsonb, 1, 'Tarkan, Türkiye''de ''Megastar'' lakabıyla tanınır.', true),
('Müzik', 'Standart bir klasik gitarda kaç tel vardır?', '["4", "6", "7", "5"]'::jsonb, 1, 'Standart bir klasik veya akustik gitarda 6 tel bulunur.', true),
('Müzik', '9. Senfoni''nin ünlü bestecisi kimdir?', '["Mozart", "Chopin", "Bach", "Beethoven"]'::jsonb, 3, 'Ünlü 9. Senfoni, Ludwig van Beethoven''ın başyapıtıdır.', true),
('Müzik', 'The Beatles grubu hangi ülkeden çıkmıştır?', '["Kanada", "ABD", "İrlanda", "İngiltere"]'::jsonb, 3, 'The Beatles, İngiltere''nin Liverpool şehrinde kurulmuştur.', true),
('Müzik', 'Müzik notalarında ''Do'' notasından hemen sonra gelen nota hangisidir?', '["Fa", "Re", "Mi", "Sol"]'::jsonb, 1, 'Nota sırası Do, Re, Mi, Fa, Sol, La, Si şeklindedir.', true),
('Müzik', '''Bohemian Rhapsody'' şarkısı hangi rock grubuna aittir?', '["The Rolling Stones", "Pink Floyd", "Queen", "AC/DC"]'::jsonb, 2, 'Bohemian Rhapsody, Freddie Mercury''nin solisti olduğu Queen''in ikonik şarkısıdır.', true),
('Spor', 'Futbolda bir takım sahaya kaç oyuncuyla çıkar?', '["9", "11", "12", "10"]'::jsonb, 1, 'Futbolda her takım 1 kaleci ve 10 saha oyuncusuyla, toplam 11 kişiyle oynar.', true),
('Spor', 'Olimpiyat halkaları kaç tanedir?', '["6", "5", "4", "7"]'::jsonb, 1, 'Olimpiyat bayrağında beş kıtayı simgeleyen 5 iç içe halka bulunur.', true),
('Spor', 'Basketbolda bir maçta sahada aynı anda bir takımdan kaç oyuncu bulunur?', '["7", "5", "6", "4"]'::jsonb, 1, 'Basketbolda her takım sahada aynı anda 5 oyuncuyla mücadele eder.', true),
('Spor', 'Voleybolda bir seti kazanmak için (karar seti hariç) normalde kaç sayı gerekir?', '["30", "25", "21", "15"]'::jsonb, 1, 'Voleybolda ilk dört sette en az 2 sayı farkla 25 sayıya ulaşan seti kazanır.', true),
('Spor', 'Bir maraton koşusunun resmi mesafesi yaklaşık kaç kilometredir?', '["50 km", "21,1 km", "42,2 km", "30 km"]'::jsonb, 2, 'Resmi maraton mesafesi 42,195 kilometredir.', true),
('Spor', 'Dünyanın en ünlü dört tenis turnuvasına verilen ortak ad nedir?', '["Grand Slam", "Masters Cup", "Triple Crown", "Premier League"]'::jsonb, 0, 'Avustralya Açık, Roland-Garros, Wimbledon ve ABD Açık Grand Slam turnuvalarıdır.', true),
('Spor', 'Satranç tahtasında toplam kaç kare vardır?', '["56", "64", "72", "48"]'::jsonb, 1, 'Satranç tahtası 8x8 boyutlarında toplam 64 kareden oluşur.', true),
('Spor', 'Futbolda penaltı noktası kale çizgisinden kaç metre uzaktadır?', '["11 metre", "15 metre", "9 metre", "13 metre"]'::jsonb, 0, 'Penaltı noktası kale çizgisinden tam 11 metre uzaklıktadır.', true),
('Spor', 'UEFA Şampiyonlar Ligi''ni en fazla kazanan kulüp hangisidir?', '["Barcelona", "Real Madrid", "Bayern Münih", "AC Milan"]'::jsonb, 1, 'Real Madrid, Şampiyonlar Ligi tarihinin en çok kupa kazanan takımıdır.', true),
('Spor', '2024 Yaz Olimpiyatları hangi şehirde düzenlenmiştir?', '["Tokyo", "Los Angeles", "Londra", "Paris"]'::jsonb, 3, '2024 Yaz Olimpiyat Oyunları Fransa''nın başkenti Paris''te yapılmıştır.', true),
('Edebiyat & Sanat', '''Mona Lisa'' tablosu hangi ressama aittir?', '["Raphael", "Van Gogh", "Michelangelo", "Leonardo da Vinci"]'::jsonb, 3, 'Mona Lisa, Leonardo da Vinci''nin Paris''teki Louvre Müzesi''nde sergilenen eseridir.', true),
('Edebiyat & Sanat', '''Kürk Mantolu Madonna'' romanının yazarı kimdir?', '["Peyami Safa", "Orhan Pamuk", "Yaşar Kemal", "Sabahattin Ali"]'::jsonb, 3, 'Kürk Mantolu Madonna, Sabahattin Ali''nin en ünlü romanlarından biridir.', true),
('Edebiyat & Sanat', '''Yıldızlı Gece'' tablosunun ressamı kimdir?', '["Salvador Dali", "Claude Monet", "Pablo Picasso", "Vincent van Gogh"]'::jsonb, 3, 'Yıldızlı Gece, Vincent van Gogh''un 1889 tarihli dünyaca ünlü tablosudur.', true),
('Edebiyat & Sanat', '''İnce Memed'' romanının yazarı kimdir?', '["Kemal Tahir", "Aziz Nesin", "Orhan Kemal", "Yaşar Kemal"]'::jsonb, 3, 'Çukurova destanı İnce Memed, Yaşar Kemal''in eseridir.', true),
('Edebiyat & Sanat', '''Romeo ve Juliet'' oyununun yazarı kimdir?', '["Victor Hugo", "William Shakespeare", "Lev Tolstoy", "Charles Dickens"]'::jsonb, 1, 'Romeo ve Juliet, William Shakespeare''in ünlü trajedisidir.', true),
('Edebiyat & Sanat', 'Nobel Edebiyat Ödülü''nü kazanan ilk Türk yazar kimdir?', '["Elif Şafak", "Orhan Pamuk", "Oğuz Atay", "Yaşar Kemal"]'::jsonb, 1, 'Orhan Pamuk, 2006 yılında Nobel Edebiyat Ödülü''nü kazanmıştır.', true),
('Edebiyat & Sanat', '''Sefiller'' romanının yazarı kimdir?', '["Alexandre Dumas", "Jules Verne", "Honoré de Balzac", "Victor Hugo"]'::jsonb, 3, 'Sefiller, Fransız yazar Victor Hugo''nun başyapıtıdır.', true),
('Edebiyat & Sanat', '''Suç ve Ceza'' romanı hangi ünlü yazara aittir?', '["Nikolay Gogol", "Lev Tolstoy", "Fyodor Dostoyevski", "Anton Çehov"]'::jsonb, 2, 'Suç ve Ceza, Fyodor Dostoyevski tarafından yazılmıştır.', true),
('Edebiyat & Sanat', '''Kaplumbağa Terbiyecisi'' tablosu hangi Türk ressama aittir?', '["İbrahim Çallı", "Abidin Dino", "Şeker Ahmet Paşa", "Osman Hamdi Bey"]'::jsonb, 3, 'Kaplumbağa Terbiyecisi, Osman Hamdi Bey''in 1906 tarihli eseridir.', true),
('Edebiyat & Sanat', '''Küçük Prens'' kitabının yazarı kimdir?', '["Antoine de Saint-Exupéry", "Roald Dahl", "Hans Christian Andersen", "J.K. Rowling"]'::jsonb, 0, 'Küçük Prens, Fransız yazar ve pilot Antoine de Saint-Exupéry tarafından yazılmıştır.', true),
('Yemek & Kültür', 'Hangi şehir baklavasıyla dünyaca ünlüdür?', '["Bursa", "Gaziantep", "Kayseri", "Adana"]'::jsonb, 1, 'Gaziantep baklavası AB tescilli coğrafi işarete sahip dünyaca ünlü bir tatlıdır.', true),
('Yemek & Kültür', 'Suşi hangi ülkenin geleneksel yemeğidir?', '["Japonya", "Tayland", "Güney Kore", "Çin"]'::jsonb, 0, 'Suşi, Japon mutfağının en bilinen yemeklerinden biridir.', true),
('Yemek & Kültür', 'Pizza ve makarnasıyla ünlü ülke hangisidir?', '["İtalya", "İspanya", "Yunanistan", "Fransa"]'::jsonb, 0, 'Pizza ve makarna İtalyan mutfağının simge lezzetleridir.', true),
('Yemek & Kültür', 'Türk kahvesi yanında genellikle ne ikram edilir?', '["Ayran", "Limonata", "Süt", "Su ve lokum"]'::jsonb, 3, 'Geleneksel Türk kahvesi sunumunda yanında su ve genellikle lokum ikram edilir.', true),
('Yemek & Kültür', 'İskender kebabı hangi ilimizle özdeşleşmiştir?', '["Ankara", "Bursa", "Konya", "Erzurum"]'::jsonb, 1, 'İskender kebabı Bursa''nın en ünlü lezzetidir.', true),
('Yemek & Kültür', 'Taco ve burrito hangi ülkenin mutfağına aittir?', '["Meksika", "Brezilya", "İspanya", "Arjantin"]'::jsonb, 0, 'Taco ve burrito Meksika mutfağının popüler yemekleridir.', true),
('Yemek & Kültür', 'Kayseri mutfağının mantı dışında en ünlü lezzeti hangisidir?', '["Biber salçası", "Tantuni", "Künefe", "Pastırma"]'::jsonb, 3, 'Kayseri pastırması ve sucuğuyla Türkiye genelinde ün kazanmıştır.', true),
('Yemek & Kültür', 'Dünyada en çok tüketilen sıcak içeceklerden biri olan kahvenin çekirdeği aslında nedir?', '["Çiçek yaprağı", "Meyve çekirdeği", "Ağaç kabuğu", "Kök parçası"]'::jsonb, 1, 'Kahve çekirdeği, kahve ağacının kırmızı meyvesinin içindeki tohumdur.', true),
('Bilim & Doğa', 'Güneş''e en yakın gezegen hangisidir?', '["Mars", "Venüs", "Dünya", "Merkür"]'::jsonb, 3, 'Merkür, Güneş''e en yakın gezegendir.', true),
('Bilim & Doğa', 'Su deniz seviyesinde kaç santigrat derecede kaynar?', '["80°C", "110°C", "90°C", "100°C"]'::jsonb, 3, 'Saf su deniz seviyesinde (1 atm basınçta) 100°C''de kaynar.', true),
('Bilim & Doğa', 'Karada yaşayan en hızlı hayvan hangisidir?', '["At", "Aslan", "Çita", "Leopar"]'::jsonb, 2, 'Çita, kısa mesafede saatte 100 km''nin üzerine çıkabilen en hızlı kara hayvanıdır.', true),
('Bilim & Doğa', 'Dünyadaki en büyük memeli hayvan hangisidir?', '["Afrika fili", "Mavi balina", "Zürafa", "Beyaz köpekbalığı"]'::jsonb, 1, 'Mavi balina, Dünya''da yaşamış bilinen en büyük canlıdır.', true),
('Bilim & Doğa', 'Periyodik tabloda ''O'' simgesi hangi elementi gösterir?', '["Osmiyum", "Altın", "Azot", "Oksijen"]'::jsonb, 3, 'O simgesi oksijen elementine aittir.', true),
('Bilim & Doğa', 'Bir yılda normalde (artık yıl hariç) kaç gün vardır?', '["365", "360", "364", "366"]'::jsonb, 0, 'Normal bir takvim yılında 365 gün, artık yıllarda ise 366 gün bulunur.', true),
('Bilim & Doğa', 'İnsan vücudundaki en büyük organ hangisidir?', '["Akciğer", "Karaciğer", "Kalp", "Deri"]'::jsonb, 3, 'Deri, hem yüzey alanı hem ağırlık açısından insan vücudunun en büyük organıdır.', true),
('Bilim & Doğa', 'Kutup ayıları doğal olarak hangi bölgede yaşar?', '["Arktik (Kuzey Kutbu)", "Antarktika (Güney Kutbu)", "Patagonya", "Himalayalar"]'::jsonb, 0, 'Kutup ayıları Kuzey Kutbu (Arktik) çevresinde yaşar; penguenler ise Güney Yarımküre''dedir.', true),
('Spor', 'Bir futbol maçında ''hat-trick'' yapmak ne anlama gelir?', '["Tek maçta üç gol atmak", "Üç sarı kart görmek", "Üç asist yapmak", "Üç penaltı kurtarmak"]'::jsonb, 0, 'Hat-trick, bir oyuncunun aynı maçta üç gol atması demektir.', true),
('Günlük Hayat', 'Trafik ışıklarında ''dur'' anlamına gelen renk hangisidir?', '["Kırmızı", "Mavi", "Yeşil", "Sarı"]'::jsonb, 0, 'Kırmızı ışık durmayı, sarı hazırlanmayı, yeşil ise geçmeyi ifade eder.', true),
('Günlük Hayat', 'Gökkuşağında geleneksel olarak kaç renk sayılır?', '["8", "7", "6", "5"]'::jsonb, 1, 'Gökkuşağı geleneksel olarak 7 renkten oluşur (kırmızı, turuncu, sarı, yeşil, mavi, lacivert, mor).', true),
('Günlük Hayat', 'İngilizce''de ''hoşça kal'' anlamına gelen en yaygın ifade hangisidir?', '["Sorry", "Please", "Hello", "Goodbye"]'::jsonb, 3, 'Goodbye, İngilizce''de ''hoşça kal / güle güle'' anlamına gelir.', true),
('Günlük Hayat', 'Bir haftada kaç saat vardır?', '["144", "180", "168", "192"]'::jsonb, 2, '7 gün × 24 saat = 168 saattir.', true),
('Günlük Hayat', 'Mors alfabesinde ''SOS'' yardım çağrısı hangi sembollerle yazılır?', '["3 nokta, 3 çizgi, 3 nokta", "2 nokta, 2 çizgi, 2 nokta", "4 nokta, 2 çizgi", "3 çizgi, 3 nokta, 3 çizgi"]'::jsonb, 0, 'SOS sinyali Mors alfabesinde ''... --- ...'' (3 nokta, 3 çizgi, 3 nokta) şeklindedir.', true),
('Günlük Hayat', 'Japonya''nın para birimi hangisidir?', '["Yen", "Dolar", "Won", "Yuan"]'::jsonb, 0, 'Japonya''nın resmi para birimi Japon Yeni''dir.', true),
('Günlük Hayat', 'Avrupa Birliği''nin ortak para birimi olan Euro''nun simgesi hangisidir?', '["€", "£", "¥", "$"]'::jsonb, 0, 'Euro''nun uluslararası simgesi € işaretidir.', true),
('Günlük Hayat', 'Bir satranç oyununda iki tarafın başlangıçta toplam kaç taşı vardır?', '["16", "24", "32", "36"]'::jsonb, 2, 'Satrançta her oyuncunun 16 taşı vardır; toplamda 32 taşla başlanır.', true),
('Günlük Hayat', 'Dünyadaki en büyük sıcak olmayan (kutup) çölü hangisidir?', '["Antarktika", "Atacama Çölü", "Gobi Çölü", "Sahra Çölü"]'::jsonb, 0, 'Antarktika, çok düşük yağış miktarıyla dünyanın en büyük çölü kabul edilir.', true)
on conflict (question) do update set
  category = excluded.category,
  options = excluded.options,
  correct_index = excluded.correct_index,
  explanation = excluded.explanation,
  is_active = true;

-- Filter question selection to active questions only (preserving existing quiz_answers FKs).

create or replace function public.start_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_question_id uuid;
  v_asked jsonb := '[]'::jsonb;
  v_player record;
  v_player_ids uuid[];
  v_player_count integer;
  v_undercover_count integer;
  v_pair public.undercover_word_pairs%rowtype;
  v_index integer;
begin
  if v_user_id is null then raise exception 'authentication_required'; end if;
  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;
  select count(*) into v_player_count from public.room_players where room_id = p_room_id;
  if v_player_count < 2 then raise exception 'need_two_players'; end if;
  if v_room.game_key = 'undercover' and v_player_count < 3 then raise exception 'need_three_players'; end if;
  if v_room.game_key = 'quick_quiz' then
    select id into v_question_id from public.quiz_questions where is_active = true order by random() limit 1;
    if v_question_id is null then raise exception 'quiz_questions_empty'; end if;
    v_asked := jsonb_build_array(v_question_id::text);
  elsif v_room.game_key = 'undercover' then
    select array_agg(user_id order by random()) into v_player_ids from public.room_players where room_id = p_room_id;
    v_undercover_count := case when v_player_count >= 12 then 3 when v_player_count >= 7 then 2 else 1 end;
    select * into v_pair from public.undercover_word_pairs order by random() limit 1;
    if v_pair.id is null then raise exception 'undercover_words_empty'; end if;
    delete from public.undercover_votes where room_id = p_room_id;
    delete from public.undercover_roles where room_id = p_room_id;
    for v_index in 1..array_length(v_player_ids, 1) loop
      insert into public.undercover_roles (room_id, user_id, role_key, secret_word)
      values (
        p_room_id,
        v_player_ids[v_index],
        case when v_index <= v_undercover_count then 'undercover' else 'civilian' end,
        case when v_index <= v_undercover_count then v_pair.undercover_word else v_pair.civilian_word end
      );
    end loop;
  end if;
  insert into public.game_sessions (room_id, game_key, state, current_round, started_at)
  values (
    p_room_id,
    v_room.game_key,
    case
      when v_room.game_key = 'quick_quiz' then jsonb_build_object(
        'question_id', v_question_id,
        'question_number', 1,
        'total_questions', 10,
        'duration_seconds', 15,
        'question_started_at', now(),
        'asked_ids', v_asked
      )
      when v_room.game_key = 'undercover' then jsonb_build_object(
        'phase', 'describing',
        'round', 1,
        'votes_received', 0,
        'category', v_pair.category
      )
      else '{}'::jsonb
    end,
    1,
    now()
  )
  on conflict (room_id) do update set
    game_key = excluded.game_key,
    state = excluded.state,
    current_round = excluded.current_round,
    started_at = excluded.started_at,
    updated_at = now();
  if v_room.game_key = 'quick_quiz' then
    for v_player in select user_id from public.room_players where room_id = p_room_id loop
      insert into public.quiz_scores (room_id, user_id, score)
      values (p_room_id, v_player.user_id, 0)
      on conflict (room_id, user_id) do update set score = 0, updated_at = now();
    end loop;
    delete from public.quiz_answers where room_id = p_room_id;
  end if;
  update public.rooms set status = 'playing' where id = p_room_id;
end;
$function$;

create or replace function public.advance_quiz_question(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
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
  if v_user_id is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  select * into v_session from public.game_sessions where room_id = p_room_id and game_key = 'quick_quiz' for update;
  if not found then raise exception 'quiz_session_not_found'; end if;
  v_started_at := (v_session.state->>'question_started_at')::timestamptz;
  v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
  if now() < v_started_at + make_interval(secs => v_duration) then raise exception 'question_not_expired'; end if;
  v_number := coalesce((v_session.state->>'question_number')::integer, 1);
  v_total := coalesce((v_session.state->>'total_questions')::integer, 10);
  if v_number >= v_total then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;
  v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
  select q.id into v_question_id from public.quiz_questions q where q.is_active = true and not (v_asked @> jsonb_build_array(q.id::text)) order by random() limit 1;
  if v_question_id is null then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;
  v_asked := v_asked || jsonb_build_array(v_question_id::text);
  update public.game_sessions set
    current_round = v_number + 1,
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
$function$;

create or replace function public.advance_expired_quiz_questions()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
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
      and now() >= (gs.state->>'question_started_at')::timestamptz + make_interval(secs => coalesce((gs.state->>'duration_seconds')::integer, 15))
    order by (gs.state->>'question_started_at')::timestamptz
    limit 100
  loop
    select * into v_room from public.rooms where id = v_room_id for update skip locked;
    if not found then continue; end if;
    select * into v_session from public.game_sessions where room_id = v_room_id and game_key = 'quick_quiz' for update;
    if not found then continue; end if;
    v_started_at := (v_session.state->>'question_started_at')::timestamptz;
    v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
    if now() < v_started_at + make_interval(secs => v_duration) or v_room.status <> 'playing' then continue; end if;
    v_number := coalesce((v_session.state->>'question_number')::integer, 1);
    v_total := coalesce((v_session.state->>'total_questions')::integer, 10);
    if v_number >= v_total then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = v_room_id;
      v_processed := v_processed + 1;
      continue;
    end if;
    v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
    select q.id into v_question_id from public.quiz_questions q where q.is_active = true and not (v_asked @> jsonb_build_array(q.id::text)) order by random() limit 1;
    if v_question_id is null then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = v_room_id;
      v_processed := v_processed + 1;
      continue;
    end if;
    v_asked := v_asked || jsonb_build_array(v_question_id::text);
    update public.game_sessions set
      current_round = v_number + 1,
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
$function$;



-- ============================================================================
-- supabase/migrations/0022_quick_quiz_more_general_knowledge.sql
-- ============================================================================

-- First 50 of 150 additional Turkish general-knowledge questions.
-- 0021 contains 100 active questions; this migration raises the active pool to 150.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active)
values
('Coğrafya','Dünyanın en büyük adası hangisidir?','["Grönland","Madagaskar","Borneo","Yeni Gine"]'::jsonb,0,'Grönland, kıta sayılmadığında dünyanın en büyük adasıdır.',true),
('Coğrafya','İsviçre''nin federal başkenti hangisidir?','["Zürih","Bern","Cenevre","Lozan"]'::jsonb,1,'İsviçre''nin federal şehri Bern''dir.',true),
('Coğrafya','Fiyortlarıyla ünlü ülke hangisidir?','["Danimarka","Norveç","Finlandiya","İsveç"]'::jsonb,1,'Norveç kıyıları fiyortlarıyla tanınır.',true),
('Coğrafya','Kilimanjaro hangi ülkededir?','["Kenya","Tanzanya","Uganda","Etiyopya"]'::jsonb,1,'Kilimanjaro Tanzanya''dadır.',true),
('Coğrafya','Panama Kanalı hangi okyanusları bağlar?','["Atlas ve Hint","Atlas ve Pasifik","Hint ve Pasifik","Pasifik ve Arktik"]'::jsonb,1,'Panama Kanalı Atlas ve Pasifik okyanuslarını bağlar.',true),
('Coğrafya','Mısır''dan geçerek Akdeniz''e dökülen nehir hangisidir?','["Amazon","Nil","Kongo","Nijer"]'::jsonb,1,'Nil Nehri Akdeniz''e dökülür.',true),
('Coğrafya','Avrupa ile Asya arasındaki geleneksel sınır sıradağlarından biri hangisidir?','["Andlar","Ural Dağları","Alpler","Kayalık Dağlar"]'::jsonb,1,'Ural Dağları geleneksel Avrupa-Asya sınırının bir bölümüdür.',true),
('Coğrafya','Dünyanın en derin okyanus noktası hangi çukurdadır?','["Tonga","Mariana","Java","Porto Riko"]'::jsonb,1,'Challenger Deep, Mariana Çukuru''ndadır.',true),
('Coğrafya','İspanya ile Fransa arasında uzanan sıradağ hangisidir?','["Alpler","Apeninler","Pirene Dağları","Karpatlar"]'::jsonb,2,'Pirene Dağları İspanya ve Fransa arasında uzanır.',true),
('Coğrafya','Ekvator kaç derece enlemidir?','["0°","23,5°","45°","66,5°"]'::jsonb,0,'Ekvator 0 derece enlemidir.',true),
('Tarih','Magna Carta hangi ülkede kabul edilmiştir?','["Fransa","İngiltere","İspanya","Almanya"]'::jsonb,1,'Magna Carta 1215 yılında İngiltere''de kabul edilmiştir.',true),
('Tarih','Fransız Devrimi hangi yıl başlamıştır?','["1776","1789","1815","1848"]'::jsonb,1,'Fransız Devrimi 1789''da başlamıştır.',true),
('Tarih','Sanayi Devrimi ilk olarak hangi ülkede başladı?','["İngiltere","Fransa","ABD","Almanya"]'::jsonb,0,'Sanayi Devrimi 18. yüzyılda İngiltere''de başladı.',true),
('Tarih','Pompeii hangi yanardağın patlamasıyla kül altında kaldı?','["Etna","Vezüv","Hekla","Stromboli"]'::jsonb,1,'Pompeii, Vezüv''ün MS 79''daki patlamasıyla gömüldü.',true),
('Tarih','Çivi yazısını ilk geliştiren uygarlık hangisidir?','["Sümerler","Romalılar","Fenikeliler","Persler"]'::jsonb,0,'Çivi yazısı ilk olarak Sümerler tarafından geliştirildi.',true),
('Tarih','Berlin Duvarı hangi yıl yıkıldı?','["1987","1989","1991","1993"]'::jsonb,1,'Berlin Duvarı 1989''da yıkıldı.',true),
('Tarih','Rönesans hareketi hangi ülkede başladı?','["Fransa","İtalya","İngiltere","İspanya"]'::jsonb,1,'Rönesans 14. yüzyılda İtalya''da başladı.',true),
('Tarih','Birinci Dünya Savaşı hangi yıl sona erdi?','["1916","1917","1918","1919"]'::jsonb,2,'Birinci Dünya Savaşı 1918''de ateşkesle sona erdi.',true),
('Tarih','Rosetta Taşı hangi yazının çözülmesine yardımcı oldu?','["Çivi yazısı","Mısır hiyeroglifleri","Latin alfabesi","Runik yazı"]'::jsonb,1,'Rosetta Taşı Mısır hiyerogliflerinin çözümünde anahtar oldu.',true),
('Tarih','Antik Olimpiyat Oyunları nerede düzenlenirdi?','["Roma","Olympia","Atina","Sparta"]'::jsonb,1,'Antik oyunlar Yunanistan''daki Olympia''da düzenlenirdi.',true),
('Bilim','Elektrik akımının SI birimi hangisidir?','["Volt","Amper","Ohm","Watt"]'::jsonb,1,'Elektrik akımının SI birimi amperdir.',true),
('Bilim','Kuvvetin SI birimi hangisidir?','["Joule","Pascal","Newton","Watt"]'::jsonb,2,'Kuvvet newton ile ölçülür.',true),
('Bilim','Katının doğrudan gaza dönüşmesine ne denir?','["Yoğuşma","Donma","Süblimleşme","Erime"]'::jsonb,2,'Süblimleşme katının sıvı olmadan gaz hâline geçmesidir.',true),
('Bilim','Saf suyun pH değeri yaklaşık kaçtır?','["3","5","7","10"]'::jsonb,2,'25°C''de saf suyun pH değeri yaklaşık 7''dir.',true),
('Bilim','İnsan vücudunda kanı süzen organ hangisidir?','["Mide","Böbrek","Dalak","Pankreas"]'::jsonb,1,'Böbrekler kandaki atıkları süzer.',true),
('Bilim','Bir elementin atom numarasını ne belirler?','["Proton sayısı","Nötron sayısı","Elektron katmanı","Kütle numarası"]'::jsonb,0,'Atom numarası proton sayısına eşittir.',true),
('Bilim','Sesin havadaki hızı oda sıcaklığında yaklaşık kaç m/s''dir?','["34","343","1.430","3.000"]'::jsonb,1,'Ses havada yaklaşık 343 m/s hızla yayılır.',true),
('Bilim','DNA''nın çift sarmal modeliyle özdeşleşen bilim insanları kimlerdir?','["Newton ve Galileo","Watson ve Crick","Curie ve Pasteur","Bohr ve Planck"]'::jsonb,1,'Watson ve Crick DNA''nın çift sarmal modelini yayımladı.',true),
('Bilim','Alyuvarların temel görevi nedir?','["Oksijen taşımak","Sindirim","Hormon üretmek","Kemik yapmak"]'::jsonb,0,'Alyuvarlardaki hemoglobin oksijen taşır.',true),
('Bilim','Atomun merkezinde hangi bölüm bulunur?','["Elektron bulutu","Çekirdek","Yörünge","İyon"]'::jsonb,1,'Atom çekirdeği proton ve nötronlardan oluşur.',true),
('Doğa','Yarasalar hangi hayvan sınıfına girer?','["Kuşlar","Sürüngenler","Memeliler","Amfibiler"]'::jsonb,2,'Yarasalar uçabilen memelilerdir.',true),
('Doğa','Dünyanın en büyük yaşayan kuşu hangisidir?','["Kartal","Deve kuşu","Albatros","Kondor"]'::jsonb,1,'Deve kuşu yaşayan en büyük kuş türüdür.',true),
('Doğa','Aşağıdakilerden hangisi amfibi bir hayvandır?','["Kurbağa","Kaplumbağa","Yunus","Kartal"]'::jsonb,0,'Kurbağalar amfibi sınıfındadır.',true),
('Doğa','Bitkide suyu kökten yapraklara taşıyan doku hangisidir?','["Floem","Ksilem","Epidermis","Kambiyum"]'::jsonb,1,'Ksilem su ve mineralleri taşır.',true),
('Doğa','Arılar ekosistemde en çok hangi sürece katkı sağlar?','["Toprak aşındırma","Tozlaşma","Oksijen tüketimi","Taş oluşumu"]'::jsonb,1,'Arılar çiçeklerin tozlaşmasına yardımcı olur.',true),
('Teknoloji','Alan adlarını IP adreslerine çeviren sistem hangisidir?','["HTTP","DNS","FTP","HTML"]'::jsonb,1,'DNS alan adlarını IP adreslerine çözümler.',true),
('Teknoloji','Bilgisayarda geçici çalışma belleği hangisidir?','["SSD","RAM","ROM","GPU"]'::jsonb,1,'RAM çalışan programların geçici verilerini tutar.',true),
('Teknoloji','Web sayfalarının görünümünü biçimlendiren dil hangisidir?','["SQL","CSS","Python","C"]'::jsonb,1,'CSS web sayfalarının stilini belirler.',true),
('Teknoloji','Grafik işlemlerini hızlandıran donanım hangisidir?','["GPU","PSU","HDD","NIC"]'::jsonb,0,'GPU grafik ve paralel işlem yüklerini hızlandırır.',true),
('Teknoloji','HTTPS bağlantılarında yaygın olarak hangi güvenlik protokolü kullanılır?','["TLS","SMTP","DHCP","NTP"]'::jsonb,0,'HTTPS bağlantıları TLS ile korunur.',true),
('Edebiyat & Sanat','Don Kişot romanının yazarı kimdir?','["Miguel de Cervantes","Dante","Goethe","Molière"]'::jsonb,0,'Don Kişot, Cervantes''in eseridir.',true),
('Edebiyat & Sanat','Guernica tablosunu kim yapmıştır?','["Claude Monet","Pablo Picasso","Edvard Munch","Paul Cézanne"]'::jsonb,1,'Guernica, Pablo Picasso''nun eseridir.',true),
('Edebiyat & Sanat','Düşünen Adam heykelinin sanatçısı kimdir?','["Auguste Rodin","Donatello","Bernini","Henry Moore"]'::jsonb,0,'Düşünen Adam, Auguste Rodin''in heykelidir.',true),
('Edebiyat & Sanat','İlahi Komedya''nın yazarı kimdir?','["Dante Alighieri","Petrarca","Boccaccio","Ariosto"]'::jsonb,0,'İlahi Komedya, Dante tarafından yazılmıştır.',true),
('Edebiyat & Sanat','1984 romanının yazarı kimdir?','["George Orwell","Aldous Huxley","Ray Bradbury","H.G. Wells"]'::jsonb,0,'1984, George Orwell''in distopik romanıdır.',true),
('Müzik','Dört Mevsim konçertolarının bestecisi kimdir?','["Vivaldi","Chopin","Schubert","Debussy"]'::jsonb,0,'Dört Mevsim, Antonio Vivaldi''nin eseridir.',true),
('Müzik','Caz müziğinin doğduğu şehir olarak hangisi anılır?','["New Orleans","Chicago","New York","Los Angeles"]'::jsonb,0,'Caz müziği New Orleans''ta gelişmiştir.',true),
('Müzik','Bir orkestrayı yöneten kişiye ne denir?','["Solist","Besteci","Orkestra şefi","Librettist"]'::jsonb,2,'Orkestra şefi müzisyenleri yönetir.',true),
('Müzik','The Beatles hangi şehirde kurulmuştur?','["Londra","Liverpool","Manchester","Birmingham"]'::jsonb,1,'The Beatles Liverpool''da kurulmuştur.',true),
('Spor','Teniste sıfır puan hangi terimle ifade edilir?','["Love","Deuce","Fault","Ace"]'::jsonb,0,'Tenis skorlamasında sıfır puan love olarak adlandırılır.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;



-- ============================================================================
-- supabase/migrations/0023_quick_quiz_more_general_knowledge.sql
-- ============================================================================

-- Second 50 additional Turkish general-knowledge questions.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active)
values
('Türkiye','Türkiye''nin en büyük adası hangisidir?','["Bozcaada","Marmara Adası","Gökçeada","Büyükada"]'::jsonb,2,'Gökçeada Türkiye''nin en büyük adasıdır.',true),
('Türkiye','Sümela Manastırı hangi ilimizdedir?','["Rize","Trabzon","Artvin","Giresun"]'::jsonb,1,'Sümela Manastırı Trabzon''un Maçka ilçesindedir.',true),
('Türkiye','Safranbolu hangi ilimize bağlıdır?','["Bolu","Kastamonu","Karabük","Çankırı"]'::jsonb,2,'Safranbolu Karabük ilindedir.',true),
('Türkiye','Truva Antik Kenti hangi ilimizdedir?','["İzmir","Çanakkale","Balıkesir","Aydın"]'::jsonb,1,'Truva Antik Kenti Çanakkale''dedir.',true),
('Türkiye','Türkiye''nin en uzun nehri hangisidir?','["Fırat","Dicle","Kızılırmak","Sakarya"]'::jsonb,2,'Kızılırmak Türkiye sınırları içindeki en uzun nehirdir.',true),
('Türkiye','Nemrut Dağı heykelleri hangi ilimizdedir?','["Adıyaman","Malatya","Van","Şanlıurfa"]'::jsonb,0,'Nemrut Dağı heykelleri Adıyaman''dadır.',true),
('Türkiye','Türkiye''de çay tarımı en çok hangi bölgede yapılır?','["Ege","Karadeniz","Marmara","Akdeniz"]'::jsonb,1,'Çay tarımı özellikle Doğu Karadeniz''de yoğunlaşır.',true),
('Türkiye','Türkiye''nin en yüksek dağı hangisidir?','["Erciyes","Kaçkar","Ağrı","Süphan"]'::jsonb,2,'Ağrı Dağı 5.137 metre yüksekliğindedir.',true),
('Türkiye','Pamukkale hangi ilimizdedir?','["Aydın","Muğla","Denizli","Manisa"]'::jsonb,2,'Pamukkale travertenleri Denizli''dedir.',true),
('Türkiye','Türkiye''nin en büyük gölü hangisidir?','["Tuz Gölü","Van Gölü","Beyşehir Gölü","Eğirdir Gölü"]'::jsonb,1,'Van Gölü Türkiye''nin yüzölçümü bakımından en büyük gölüdür.',true),
('Coğrafya','Avustralya''nın başkenti hangisidir?','["Melbourne","Perth","Canberra","Sidney"]'::jsonb,2,'Avustralya''nın başkenti Canberra''dır.',true),
('Coğrafya','Dünyanın en küçük ülkesi hangisidir?','["Liechtenstein","San Marino","Vatikan","Monako"]'::jsonb,2,'Vatikan yüzölçümü bakımından dünyanın en küçük ülkesidir.',true),
('Coğrafya','Machu Picchu hangi ülkededir?','["Brezilya","Meksika","Peru","Şili"]'::jsonb,2,'Machu Picchu Peru''daki And Dağları''ndadır.',true),
('Coğrafya','Brezilya''nın resmi dili hangisidir?','["İspanyolca","İtalyanca","Portekizce","Fransızca"]'::jsonb,2,'Brezilya''nın resmi dili Portekizcedir.',true),
('Coğrafya','Dünyanın en büyük okyanusu hangisidir?','["Pasifik","Atlas","Arktik","Hint"]'::jsonb,0,'Pasifik Okyanusu dünyanın en büyük okyanusudur.',true),
('Coğrafya','Kanada''nın başkenti hangisidir?','["Toronto","Montreal","Ottawa","Vancouver"]'::jsonb,2,'Kanada''nın başkenti Ottawa''dır.',true),
('Tarih','Titanik hangi yıl batmıştır?','["1916","1920","1912","1908"]'::jsonb,2,'Titanik 1912 yılında batmıştır.',true),
('Tarih','Osmanlı Devleti''nin ilk başkenti olarak genellikle hangi şehir kabul edilir?','["İstanbul","Konya","Edirne","Bursa"]'::jsonb,3,'Bursa Osmanlı''nın ilk büyük başkentidir.',true),
('Tarih','Ay''a ilk ayak basan insan kimdir?','["Yuri Gagarin","Neil Armstrong","Buzz Aldrin","Michael Collins"]'::jsonb,1,'Neil Armstrong 1969''da Ay''a ilk ayak basan insandır.',true),
('Tarih','Mısır piramitlerinden en büyüğü hangisidir?','["Mikerinos","Keops","Kefren","Sakkara"]'::jsonb,1,'Keops Piramidi Giza''daki en büyük piramittir.',true),
('Bilim','Güneş''e en yakın gezegen hangisidir?','["Mars","Venüs","Dünya","Merkür"]'::jsonb,3,'Merkür Güneş''e en yakın gezegendir.',true),
('Bilim','Su deniz seviyesinde kaç derecede kaynar?','["80°C","110°C","90°C","100°C"]'::jsonb,3,'Saf su deniz seviyesinde 100°C''de kaynar.',true),
('Bilim','Karada yaşayan en hızlı hayvan hangisidir?','["At","Aslan","Çita","Leopar"]'::jsonb,2,'Çita kısa mesafede en hızlı kara hayvanıdır.',true),
('Bilim','Dünyadaki en büyük memeli hangisidir?','["Afrika fili","Mavi balina","Zürafa","Beyaz köpekbalığı"]'::jsonb,1,'Mavi balina bilinen en büyük hayvandır.',true),
('Bilim','Periyodik tabloda O simgesi hangi elementi gösterir?','["Osmiyum","Altın","Azot","Oksijen"]'::jsonb,3,'O simgesi oksijen elementine aittir.',true),
('Bilim','İnsan vücudundaki en büyük organ hangisidir?','["Akciğer","Karaciğer","Kalp","Deri"]'::jsonb,3,'Deri insan vücudunun en büyük organıdır.',true),
('Doğa','Kutup ayıları doğal olarak hangi bölgede yaşar?','["Arktik","Antarktika","Patagonya","Himalayalar"]'::jsonb,0,'Kutup ayıları Arktik bölgesinde yaşar.',true),
('Doğa','Penguenlerin doğal yaşam alanı ağırlıklı olarak hangi yarımkürededir?','["Kuzey","Güney","Her iki kutup","Ekvator"]'::jsonb,1,'Penguen türleri doğal olarak Güney Yarımküre''de yaşar.',true),
('Doğa','Ağaçların yaşını tahmin etmekte hangi yapı incelenir?','["Yaprak damarları","Yıllık halkalar","Kök tüyleri","Çiçek sayısı"]'::jsonb,1,'Gövde halkaları ağaç yaşını tahmin etmeye yardımcı olur.',true),
('Doğa','Bukalemunların renk değiştirmesinde hangi yapı rol oynar?','["Tüyler","Deri hücreleri","Kemikler","Dişler"]'::jsonb,1,'Bukalemun derisindeki özel hücre katmanları renk değişimini sağlar.',true),
('Teknoloji','QR kısaltmasının açılımı nedir?','["Quick Response","Quality Register","Query Route","Quantum Read"]'::jsonb,0,'QR, Quick Response anlamına gelir.',true),
('Teknoloji','Bluetooth temel olarak ne sağlar?','["Kısa mesafeli kablosuz bağlantı","Uydu navigasyonu","Kablolu internet","Görüntü sıkıştırma"]'::jsonb,0,'Bluetooth yakın cihazlar arasında kablosuz iletişim sağlar.',true),
('Teknoloji','İkili sayı sisteminde hangi rakamlar kullanılır?','["0 ve 1","1 ve 2","0''dan 7''ye","0''dan 9''a"]'::jsonb,0,'İkili sistem yalnızca 0 ve 1 kullanır.',true),
('Teknoloji','GPS konum belirlemek için hangi altyapıdan yararlanır?','["Denizaltı kabloları","Uydular","Radyo teleskopları","Baz istasyonları"]'::jsonb,1,'GPS uydu sinyallerinden yararlanır.',true),
('Edebiyat & Sanat','Çığlık tablosu hangi ressamla özdeşleşmiştir?','["Edvard Munch","Salvador Dali","Paul Gauguin","Henri Matisse"]'::jsonb,0,'Çığlık Edvard Munch''un eseridir.',true),
('Edebiyat & Sanat','Louvre Müzesi hangi şehirdedir?','["Madrid","Paris","Roma","Amsterdam"]'::jsonb,1,'Louvre Müzesi Paris''tedir.',true),
('Edebiyat & Sanat','Kürk Mantolu Madonna''nın yazarı kimdir?','["Peyami Safa","Orhan Pamuk","Sabahattin Ali","Yaşar Kemal"]'::jsonb,2,'Kürk Mantolu Madonna Sabahattin Ali''nin romanıdır.',true),
('Edebiyat & Sanat','Sefiller romanının yazarı kimdir?','["Alexandre Dumas","Jules Verne","Balzac","Victor Hugo"]'::jsonb,3,'Sefiller Victor Hugo''nun romanıdır.',true),
('Edebiyat & Sanat','Romeo ve Juliet oyununun yazarı kimdir?','["Victor Hugo","William Shakespeare","Lev Tolstoy","Charles Dickens"]'::jsonb,1,'Romeo ve Juliet Shakespeare''in trajedisidir.',true),
('Müzik','Standart klasik gitarda kaç tel vardır?','["4","6","7","5"]'::jsonb,1,'Standart klasik gitarda altı tel bulunur.',true),
('Müzik','Reggae müziği hangi ülkeyle özdeşleşmiştir?','["Jamaika","Küba","Brezilya","Meksika"]'::jsonb,0,'Reggae Jamaika''da gelişmiştir.',true),
('Müzik','Saksafon hangi çalgı ailesindedir?','["Yaylı","Üflemeli","Vurmalı","Tuşlu"]'::jsonb,1,'Saksafon üflemeli çalgıdır.',true),
('Müzik','Müzikte eserin hızını belirten terim hangisidir?','["Tempo","Tını","Armoni","Ölçü"]'::jsonb,0,'Tempo müziğin çalınma hızını ifade eder.',true),
('Spor','Formula 1''de damalı bayrak neyi belirtir?','["Başlangıç","Yarışın sonu","Güvenlik aracı","Pit kapanışı"]'::jsonb,1,'Damalı bayrak yarışın sona erdiğini bildirir.',true),
('Spor','Tour de France hangi spor dalındadır?','["Atletizm","Bisiklet","Yüzme","Ralli"]'::jsonb,1,'Tour de France yol bisikleti yarışıdır.',true),
('Spor','Judo hangi ülkede ortaya çıkmıştır?','["Çin","Japonya","Kore","Tayland"]'::jsonb,1,'Judo Japonya''da geliştirilmiştir.',true),
('Spor','Satranç tahtasında toplam kaç kare vardır?','["56","64","72","48"]'::jsonb,1,'Satranç tahtası 8''e 8, toplam 64 karedir.',true),
('Spor','Futbolda hat-trick ne demektir?','["Tek maçta üç gol atmak","Üç sarı kart görmek","Üç asist yapmak","Üç penaltı kurtarmak"]'::jsonb,0,'Hat-trick bir maçta üç gol atmaktır.',true),
('Dünya Kültürü','Kimono hangi ülkenin geleneksel giysisidir?','["Çin","Japonya","Vietnam","Tayland"]'::jsonb,1,'Kimono Japon geleneksel giysisidir.',true),
('Dünya Kültürü','Samba hangi ülkenin kültüründe önemli yer tutar?','["Brezilya","Kolombiya","Peru","Şili"]'::jsonb,0,'Samba Brezilya müzik ve dans kültürünün parçasıdır.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;



-- ============================================================================
-- supabase/migrations/0024_quick_quiz_complete_250_questions.sql
-- ============================================================================

-- Final 50 additional Turkish general-knowledge questions.
-- Together with migrations 0021, 0022 and 0023 this creates a 250-question pool.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active)
values
('Türkiye','Türkiye''nin en batı ucu hangi burundur?','["İnceburun","Anamur Burnu","Avlaka Burnu","Bozburun"]'::jsonb,2,'Türkiye''nin en batı ucu Gökçeada''daki Avlaka Burnu''dur.',true),
('Türkiye','Anıtkabir hangi tepede yer alır?','["Rasattepe","Dikmen Tepesi","Çankaya Tepesi","Etlik Tepesi"]'::jsonb,0,'Anıtkabir Ankara''daki Rasattepe''de inşa edilmiştir.',true),
('Türkiye','Yedigöller Milli Parkı hangi ilimizdedir?','["Bolu","Karabük","Bartın","Düzce"]'::jsonb,0,'Yedigöller Milli Parkı Bolu sınırları içindedir.',true),
('Türkiye','Türkiye''nin plaka kodu 35 olan ili hangisidir?','["Adana","İzmir","Bursa","Antalya"]'::jsonb,1,'35 plaka kodu İzmir''e aittir.',true),
('Tarih','Ay''a ilk ayak basan insan kimdir?','["Yuri Gagarin","Neil Armstrong","Buzz Aldrin","Michael Collins"]'::jsonb,1,'Neil Armstrong 1969''da Ay''a ilk ayak basan insandır.',true),
('Tarih','Mısır piramitlerinden en büyüğü hangisidir?','["Mikerinos","Keops","Kefren","Sakkara"]'::jsonb,1,'Keops Piramidi Giza''daki en büyük piramittir.',true),
('Tarih','Titanik hangi yıl batmıştır?','["1916","1920","1912","1908"]'::jsonb,2,'Titanik 1912 yılında batmıştır.',true),
('Tarih','Osmanlı Devleti''nin ilk büyük başkenti hangisidir?','["İstanbul","Konya","Edirne","Bursa"]'::jsonb,3,'Bursa Osmanlı''nın ilk büyük başkentidir.',true),
('Tarih','Amerika''ya 1492 seferiyle ulaşan denizci kimdir?','["James Cook","Kristof Kolomb","Ferdinand Macellan","Vasco da Gama"]'::jsonb,1,'Kristof Kolomb 1492''de Atlantik''i geçerek Karayipler''e ulaştı.',true),
('Tarih','Kadeş Antlaşması hangi iki uygarlık arasında imzalanmıştır?','["Roma ve Yunan","Hitit ve Mısır","Pers ve Çin","Asur ve Babil"]'::jsonb,1,'Kadeş Antlaşması Hititler ile Mısırlılar arasında yapıldı.',true),
('Coğrafya','Sahra Çölü hangi kıtadadır?','["Asya","Güney Amerika","Avustralya","Afrika"]'::jsonb,3,'Sahra Çölü Kuzey Afrika''da yer alır.',true),
('Coğrafya','Pisa Kulesi hangi ülkededir?','["İspanya","Yunanistan","Fransa","İtalya"]'::jsonb,3,'Pisa Kulesi İtalya''dadır.',true),
('Coğrafya','Eyfel Kulesi hangi şehirdedir?','["Paris","Londra","Berlin","Roma"]'::jsonb,0,'Eyfel Kulesi Paris''tedir.',true),
('Coğrafya','Japonya''nın başkenti hangisidir?','["Yokohama","Kyoto","Osaka","Tokyo"]'::jsonb,3,'Tokyo Japonya''nın başkentidir.',true),
('Coğrafya','Dünyanın en büyük okyanusu hangisidir?','["Pasifik","Atlas","Arktik","Hint"]'::jsonb,0,'Pasifik Okyanusu dünyanın en büyük okyanusudur.',true),
('Bilim','Bir yılda artık yıl hariç kaç gün vardır?','["365","360","364","366"]'::jsonb,0,'Normal takvim yılında 365 gün vardır.',true),
('Bilim','Güneş''e en yakın gezegen hangisidir?','["Mars","Venüs","Dünya","Merkür"]'::jsonb,3,'Merkür Güneş''e en yakın gezegendir.',true),
('Bilim','Su deniz seviyesinde kaç derecede kaynar?','["80°C","110°C","90°C","100°C"]'::jsonb,3,'Saf su deniz seviyesinde 100°C''de kaynar.',true),
('Bilim','Dünyadaki en büyük memeli hangisidir?','["Afrika fili","Mavi balina","Zürafa","Beyaz köpekbalığı"]'::jsonb,1,'Mavi balina bilinen en büyük hayvandır.',true),
('Bilim','Oksijenin periyodik tablodaki simgesi nedir?','["Os","Au","N","O"]'::jsonb,3,'Oksijenin kimyasal simgesi O''dur.',true),
('Doğa','Karada yaşayan en hızlı hayvan hangisidir?','["At","Aslan","Çita","Leopar"]'::jsonb,2,'Çita kısa mesafede en hızlı kara hayvanıdır.',true),
('Doğa','Kutup ayıları doğal olarak hangi bölgede yaşar?','["Arktik","Antarktika","Patagonya","Himalayalar"]'::jsonb,0,'Kutup ayıları Arktik bölgesinde yaşar.',true),
('Doğa','Penguenlerin doğal yaşam alanı ağırlıklı olarak hangi yarımkürededir?','["Kuzey","Güney","Her iki kutup","Ekvator"]'::jsonb,1,'Penguen türleri doğal olarak Güney Yarımküre''de yaşar.',true),
('Doğa','Ağaçların yaşını tahmin etmekte hangi yapı incelenir?','["Yaprak damarları","Yıllık halkalar","Kök tüyleri","Çiçek sayısı"]'::jsonb,1,'Gövde halkaları ağaç yaşını tahmin etmeye yardımcı olur.',true),
('Doğa','Bukalemunların renk değiştirmesinde hangi yapı rol oynar?','["Tüyler","Deri hücreleri","Kemikler","Dişler"]'::jsonb,1,'Bukalemun derisindeki özel hücre katmanları renk değişimini sağlar.',true),
('Teknoloji','Bilgisayarın merkezi işlem biriminin kısaltması hangisidir?','["GPU","CPU","RAM","USB"]'::jsonb,1,'CPU merkezi işlem birimidir.',true),
('Teknoloji','QR kısaltmasının açılımı nedir?','["Quick Response","Quality Register","Query Route","Quantum Read"]'::jsonb,0,'QR, Quick Response anlamına gelir.',true),
('Teknoloji','Bluetooth temel olarak ne sağlar?','["Kısa mesafeli kablosuz bağlantı","Uydu navigasyonu","Kablolu internet","Görüntü sıkıştırma"]'::jsonb,0,'Bluetooth yakın cihazlar arasında kablosuz iletişim sağlar.',true),
('Teknoloji','GPS konum belirlemek için hangi altyapıdan yararlanır?','["Denizaltı kabloları","Uydular","Radyo teleskopları","Baz istasyonları"]'::jsonb,1,'GPS uydu sinyallerinden yararlanır.',true),
('Teknoloji','İkili sayı sisteminde hangi rakamlar kullanılır?','["0 ve 1","1 ve 2","0''dan 7''ye","0''dan 9''a"]'::jsonb,0,'İkili sistem yalnızca 0 ve 1 kullanır.',true),
('Edebiyat & Sanat','Mona Lisa tablosunun ressamı kimdir?','["Raphael","Van Gogh","Michelangelo","Leonardo da Vinci"]'::jsonb,3,'Mona Lisa Leonardo da Vinci''nin eseridir.',true),
('Edebiyat & Sanat','Çığlık tablosu hangi ressamla özdeşleşmiştir?','["Edvard Munch","Salvador Dali","Paul Gauguin","Henri Matisse"]'::jsonb,0,'Çığlık Edvard Munch''un eseridir.',true),
('Edebiyat & Sanat','Sefiller romanının yazarı kimdir?','["Alexandre Dumas","Jules Verne","Balzac","Victor Hugo"]'::jsonb,3,'Sefiller Victor Hugo''nun romanıdır.',true),
('Edebiyat & Sanat','Romeo ve Juliet oyununun yazarı kimdir?','["Victor Hugo","William Shakespeare","Lev Tolstoy","Charles Dickens"]'::jsonb,1,'Romeo ve Juliet Shakespeare''in trajedisidir.',true),
('Edebiyat & Sanat','Küçük Prens kitabının yazarı kimdir?','["Antoine de Saint-Exupéry","Roald Dahl","Hans Christian Andersen","J.K. Rowling"]'::jsonb,0,'Küçük Prens, Antoine de Saint-Exupéry tarafından yazılmıştır.',true),
('Müzik','Standart piyanoda kaç tuş bulunur?','["76","80","88","92"]'::jsonb,2,'Standart piyanoda 88 tuş bulunur.',true),
('Müzik','Eurovision 2003''ü Türkiye adına kim kazandı?','["Hadise","Tarkan","Sertab Erener","Şebnem Ferah"]'::jsonb,2,'Sertab Erener 2003''te yarışmayı kazandı.',true),
('Müzik','Bohemian Rhapsody hangi gruba aittir?','["The Rolling Stones","Pink Floyd","Queen","AC/DC"]'::jsonb,2,'Bohemian Rhapsody Queen grubunun şarkısıdır.',true),
('Müzik','Dört Mevsim konçertolarının bestecisi kimdir?','["Vivaldi","Chopin","Schubert","Debussy"]'::jsonb,0,'Dört Mevsim Antonio Vivaldi''nin eseridir.',true),
('Müzik','Bir orkestrayı yöneten kişiye ne denir?','["Solist","Besteci","Orkestra şefi","Librettist"]'::jsonb,2,'Orkestra şefi müzisyenleri yönetir.',true),
('Spor','Bir futbol maçında hat-trick ne demektir?','["Tek maçta üç gol atmak","Üç sarı kart görmek","Üç asist yapmak","Üç penaltı kurtarmak"]'::jsonb,0,'Hat-trick bir maçta üç gol atmaktır.',true),
('Spor','Satranç tahtasında toplam kaç kare vardır?','["56","64","72","48"]'::jsonb,1,'Satranç tahtası 8''e 8, toplam 64 karedir.',true),
('Spor','Voleybolda normal set kaç sayıya ulaşınca kazanılır?','["15","21","25","30"]'::jsonb,2,'İlk dört sette en az iki farkla 25 sayı gerekir.',true),
('Spor','Olimpiyat Oyunları normalde kaç yılda bir düzenlenir?','["2","3","4","5"]'::jsonb,2,'Olimpiyatların yaz ve kış organizasyonları kendi döngülerinde dört yılda birdir.',true),
('Spor','Tour de France hangi spor dalındadır?','["Atletizm","Bisiklet","Yüzme","Ralli"]'::jsonb,1,'Tour de France yol bisikleti yarışıdır.',true),
('Dünya Kültürü','Holi renk festivali en çok hangi ülkede kutlanır?','["Hindistan","Japonya","Mısır","Norveç"]'::jsonb,0,'Holi özellikle Hindistan''da kutlanır.',true),
('Dünya Kültürü','Oktoberfest hangi Alman şehrinde düzenlenir?','["Berlin","Münih","Hamburg","Köln"]'::jsonb,1,'Oktoberfest Münih''te düzenlenir.',true),
('Dünya Kültürü','Kimono hangi ülkenin geleneksel giysisidir?','["Çin","Japonya","Vietnam","Tayland"]'::jsonb,1,'Kimono Japon geleneksel giysisidir.',true),
('Dünya Kültürü','Angkor Wat hangi ülkededir?','["Laos","Kamboçya","Myanmar","Nepal"]'::jsonb,1,'Angkor Wat Kamboçya''dadır.',true),
('Yemek Kültürü','Paella hangi ülkenin yemeğidir?','["İspanya","İtalya","Fransa","Portekiz"]'::jsonb,0,'Paella İspanya''nın Valensiya bölgesiyle özdeşleşmiştir.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;



-- ============================================================================
-- supabase/migrations/0025_quick_quiz_40_unique_questions.sql
-- ============================================================================

-- 40 additional unique general-knowledge questions.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active)
values
('Türkiye','İshak Paşa Sarayı hangi ilimizdedir?','["Kars","Ağrı","Van","Erzurum"]'::jsonb,1,'İshak Paşa Sarayı Ağrı''nın Doğubayazıt ilçesindedir.',true),
('Türkiye','Aizanoi Antik Kenti hangi ilimizdedir?','["Uşak","Kütahya","Afyonkarahisar","Eskişehir"]'::jsonb,1,'Aizanoi Antik Kenti Kütahya''dadır.',true),
('Türkiye','Aspendos Antik Tiyatrosu hangi ilimizdedir?','["Muğla","Antalya","Mersin","İzmir"]'::jsonb,1,'Aspendos Antik Tiyatrosu Antalya''nın Serik ilçesindedir.',true),
('Türkiye','Türkiye''nin en güney ucu hangi burundur?','["İnceburun","Anamur Burnu","Avlaka Burnu","Baba Burnu"]'::jsonb,1,'Anamur Burnu Türkiye''nin en güney noktasıdır.',true),
('Türkiye','Türkiye''nin en batı ucu hangi burundur?','["İnceburun","Anamur Burnu","Avlaka Burnu","Baba Burnu"]'::jsonb,2,'Avlaka Burnu Gökçeada''da Türkiye''nin en batı ucudur.',true),
('Tarih','Antik Mısır''da hükümdarlara verilen unvan hangisidir?','["Sezar","Firavun","Khan","Şogun"]'::jsonb,1,'Antik Mısır hükümdarları firavun unvanını kullanırdı.',true),
('Tarih','Amerikan Bağımsızlık Bildirgesi hangi yıl kabul edildi?','["1776","1789","1812","1865"]'::jsonb,0,'Amerikan Bağımsızlık Bildirgesi 1776''da kabul edildi.',true),
('Tarih','İlk insanlı uzay uçuşunu yapan kozmonot kimdir?','["Neil Armstrong","Yuri Gagarin","John Glenn","Valentina Tereşkova"]'::jsonb,1,'Yuri Gagarin 1961''de uzaya çıkan ilk insan oldu.',true),
('Tarih','Roma İmparatorluğu''nun doğu başkenti olarak gelişen şehir hangisidir?','["Atina","Konstantinopolis","Kartaca","Pompeii"]'::jsonb,1,'Konstantinopolis Doğu Roma''nın başkentiydi.',true),
('Tarih','Antik Yunan''da demokrasiyle özdeşleşen şehir devleti hangisidir?','["Sparta","Atina","Korint","Thebai"]'::jsonb,1,'Atina antik demokrasinin gelişimiyle tanınır.',true),
('Coğrafya','Dünyanın en yüksek şelalesi hangisidir?','["Niagara","Angel Şelalesi","Victoria","Iguazu"]'::jsonb,1,'Angel Şelalesi Venezuela''dadır.',true),
('Coğrafya','Madagaskar hangi okyanusta bulunur?','["Atlas","Pasifik","Hint","Arktik"]'::jsonb,2,'Madagaskar Hint Okyanusu''ndadır.',true),
('Coğrafya','Mısır ile Suudi Arabistan arasında bulunan deniz hangisidir?','["Karadeniz","Kızıldeniz","Baltık Denizi","Adriyatik"]'::jsonb,1,'Kızıldeniz Mısır ile Arap Yarımadası arasında uzanır.',true),
('Coğrafya','Dünyanın en uzun kıta sıradağları hangisidir?','["Alpler","And Dağları","Himalayalar","Ural Dağları"]'::jsonb,1,'And Dağları Güney Amerika''nın batısı boyunca uzanır.',true),
('Coğrafya','Yeni Zelanda''nın başkenti hangisidir?','["Auckland","Christchurch","Wellington","Hamilton"]'::jsonb,2,'Yeni Zelanda''nın başkenti Wellington''dur.',true),
('Bilim','İnsan kalbinde kaç odacık bulunur?','["2","3","4","5"]'::jsonb,2,'İnsan kalbi dört odacıklıdır.',true),
('Bilim','İnsan vücudunda en fazla bulunan mineral hangisidir?','["Demir","Kalsiyum","Sodyum","Potasyum"]'::jsonb,1,'Kalsiyum vücutta en bol bulunan mineraldir.',true),
('Bilim','Bir sıvının gaz hâline geçmesine genel olarak ne denir?','["Yoğuşma","Buharlaşma","Donma","Süblimleşme"]'::jsonb,1,'Buharlaşma sıvının gaz hâline geçmesidir.',true),
('Bilim','Gökkuşağının oluşmasında su damlalarında hangi optik olaylar etkilidir?','["Yalnız soğurulma","Kırılma ve yansıma","Yalnız iletim","Manyetik alan"]'::jsonb,1,'Su damlalarında ışık kırılır, yansır ve renklere ayrılır.',true),
('Bilim','Işığın boşluktaki hızı yaklaşık kaç km/s''dir?','["30.000","150.000","300.000","3.000.000"]'::jsonb,2,'Işık boşlukta saniyede yaklaşık 300.000 kilometre yol alır.',true),
('Doğa','Koalalar doğal olarak hangi ülkede yaşar?','["Avustralya","Kanada","Brezilya","Hindistan"]'::jsonb,0,'Koalalar Avustralya''ya özgü keselilerdir.',true),
('Doğa','Balinalar solunum yapabilmek için neden yüzeye çıkar?','["Solungaç kullandıkları için","Akciğerle nefes aldıkları için","Derileriyle nefes aldıkları için","Suda oksijen ürettikleri için"]'::jsonb,1,'Balinalar memelidir ve akciğerleriyle hava solurlar.',true),
('Doğa','Kaktüsler hangi iklim koşullarına uyumludur?','["Soğuk ve nemli","Kurak ve sıcak","Kutup","Yağışlı tropik"]'::jsonb,1,'Kaktüsler su depolayarak kurak ortamlara uyum sağlar.',true),
('Doğa','Bir bal arısı bal üretiminde çiçeklerden öncelikle ne toplar?','["Nektar","Toprak","Kum","Yaprak"]'::jsonb,0,'Arılar nektarı bal üretiminde kullanır.',true),
('Teknoloji','USB kısaltmasının açılımı nedir?','["Universal Serial Bus","United System Board","User Signal Base","Unified Storage Block"]'::jsonb,0,'USB, Universal Serial Bus anlamına gelir.',true),
('Teknoloji','Wi-Fi hangi tür iletişimi sağlar?','["Kablosuz yerel ağ","Uydu yayını","Kablolu internet","Analog telefon"]'::jsonb,0,'Wi-Fi kablosuz yerel ağ bağlantısı sağlar.',true),
('Teknoloji','Bir web adresinin başındaki HTTPS neyi ifade eder?','["Güvenli HTTP bağlantısı","Görüntü formatı","Veritabanı dili","Kablosuz ağ standardı"]'::jsonb,0,'HTTPS, HTTP iletişiminin TLS ile korunmuş hâlidir.',true),
('Teknoloji','Bilgisayarda verileri uzun süre saklamak için kullanılan donanımlardan biri hangisidir?','["RAM","SSD","CPU","GPU"]'::jsonb,1,'SSD kalıcı veri depolama birimidir.',true),
('Edebiyat & Sanat','Don Kişot''un yazarı Miguel de Cervantes hangi ülkedendir?','["İtalya","İspanya","Portekiz","Fransa"]'::jsonb,1,'Miguel de Cervantes İspanyol yazardır.',true),
('Edebiyat & Sanat','Yıldızlı Gece tablosunu kim yapmıştır?','["Claude Monet","Vincent van Gogh","Pablo Picasso","Salvador Dali"]'::jsonb,1,'Yıldızlı Gece Vincent van Gogh''un eseridir.',true),
('Edebiyat & Sanat','İnce Memed romanının yazarı kimdir?','["Orhan Kemal","Yaşar Kemal","Kemal Tahir","Sabahattin Ali"]'::jsonb,1,'İnce Memed Yaşar Kemal''in romanıdır.',true),
('Müzik','Opera sanatında solistin söylediği ezgili bölüme ne denir?','["Aria","Ritim","Koro","Konçerto"]'::jsonb,0,'Aria operada solistin seslendirdiği ezgili bölümdür.',true),
('Müzik','Flamenko hangi İspanyol bölgesiyle özellikle ilişkilidir?','["Katalonya","Endülüs","Bask","Galiçya"]'::jsonb,1,'Flamenko özellikle Endülüs kültürüyle ilişkilidir.',true),
('Müzik','Saksafonun sesi hangi yolla üretilir?','["Yayla titreştirerek","Kamışlı ağızlıkla üfleyerek","Tuşlara vurarak","Tellere dokunarak"]'::jsonb,1,'Saksafon kamışlı ağızlıkla üflenen bir çalgıdır.',true),
('Spor','Golfte par terimi neyi ifade eder?','["Oyuncu sayısını","Bir çukur için öngörülen vuruş sayısını","Topun ağırlığını","Saha uzunluğunu"]'::jsonb,1,'Par bir çukuru tamamlamak için öngörülen vuruş sayısıdır.',true),
('Spor','Boks müsabakalarının yapıldığı alanın adı nedir?','["Pist","Ring","Kort","Saha"]'::jsonb,1,'Boks karşılaşmaları ring adı verilen alanda yapılır.',true),
('Dünya Kültürü','Geleneksel kilt giysisi hangi ülkeyle özdeşleşmiştir?','["İskoçya","İrlanda","Galler","İzlanda"]'::jsonb,0,'Kilt İskoç kültürüyle özdeşleşmiştir.',true),
('Dünya Kültürü','Maasai toplulukları ağırlıklı olarak hangi bölgede yaşar?','["Doğu Afrika","Kuzey Avrupa","Orta Asya","Güney Amerika"]'::jsonb,0,'Maasai halkı Kenya ve Tanzanya''da yaşar.',true),
('Yemek Kültürü','Humusun ana malzemesi hangisidir?','["Mercimek","Nohut","Kuru fasulye","Bezelye"]'::jsonb,1,'Humusun temel malzemesi nohuttur.',true),
('Yemek Kültürü','Geleneksel İtalyan risottosunda temel tahıl hangisidir?','["Bulgur","Arpa","Pirinç","Kinoa"]'::jsonb,2,'Risotto pirinçle hazırlanan İtalyan yemeğidir.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;



-- ============================================================================
-- supabase/migrations/0026_quick_quiz_250_questions_check.sql
-- ============================================================================

-- Complete the Quick Quiz bank at exactly 250 unique active questions.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active) values
('Dünya Kültürü','Geleneksel Maori halkı hangi ülkenin yerli halkıdır?','["Avustralya","Yeni Zelanda","Fiji","Papua Yeni Gine"]'::jsonb,1,'Maoriler Yeni Zelanda''nın yerli Polinezya halkıdır.',true),
('Bilim','Bir maddenin yoğunluğu nasıl hesaplanır?','["Kütle × hacim","Kütle / hacim","Hacim / kütle","Kütle + hacim"]'::jsonb,1,'Yoğunluk, kütlenin hacme bölünmesiyle hesaplanır.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;

do $$
declare n integer;
begin
 select count(*) into n from public.quiz_questions where is_active=true;
 if n <> 250 then raise exception 'Expected 250 active quiz questions, found %', n; end if;
end $$;



-- ============================================================================
-- supabase/migrations/0027_pictionary_game.sql
-- ============================================================================

-- Çiz Bakalım: 2-8 player real-time drawing and guessing game.
-- Uses the existing rooms/game_sessions model. All scoring and secret-word
-- access are server-side; clients can only submit validated RPC actions.

alter table public.rooms drop constraint if exists rooms_game_key_check;
alter table public.rooms add constraint rooms_game_key_check
  check (game_key in ('quick_quiz','undercover','charades','pictionary'));

alter table public.game_sessions drop constraint if exists game_sessions_game_key_check;
alter table public.game_sessions add constraint game_sessions_game_key_check
  check (game_key in ('quick_quiz','undercover','charades','pictionary'));

create table if not exists public.drawing_word_bank (
  id bigint generated by default as identity primary key,
  category text not null default 'Genel',
  word text not null,
  difficulty text not null default 'easy' check (difficulty in ('easy','medium','hard')),
  unique (category, word)
);

create table if not exists public.drawing_private_words (
  room_id uuid not null references public.rooms(id) on delete cascade,
  turn_number integer not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  word_id bigint not null references public.drawing_word_bank(id),
  created_at timestamptz not null default now(),
  primary key (room_id, turn_number),
  unique (room_id, user_id, turn_number)
);

create table if not exists public.drawing_scores (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  score integer not null default 0 check (score >= 0),
  correct_guesses integer not null default 0,
  primary key (room_id, user_id)
);

create table if not exists public.drawing_guesses (
  id bigint generated by default as identity primary key,
  room_id uuid not null references public.rooms(id) on delete cascade,
  turn_number integer not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  guess text not null,
  is_correct boolean not null default false,
  points_awarded integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.drawing_strokes (
  id bigint generated by default as identity primary key,
  room_id uuid not null references public.rooms(id) on delete cascade,
  turn_number integer not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  points jsonb not null,
  color text not null default '#171329',
  stroke_width numeric not null default 4 check (stroke_width between 1 and 32),
  is_eraser boolean not null default false,
  created_at timestamptz not null default now(),
  check (jsonb_typeof(points) = 'array' and jsonb_array_length(points) between 1 and 4000)
);

create index if not exists drawing_strokes_room_turn_idx
  on public.drawing_strokes(room_id, turn_number, id);
create index if not exists drawing_guesses_room_turn_idx
  on public.drawing_guesses(room_id, turn_number, created_at);
create index if not exists drawing_private_words_room_idx
  on public.drawing_private_words(room_id, turn_number);

alter table public.drawing_word_bank enable row level security;
alter table public.drawing_private_words enable row level security;
alter table public.drawing_scores enable row level security;
alter table public.drawing_guesses enable row level security;
alter table public.drawing_strokes enable row level security;

drop policy if exists drawing_scores_member_read on public.drawing_scores;
create policy drawing_scores_member_read on public.drawing_scores
for select to authenticated using (public.is_room_member(room_id));

drop policy if exists drawing_guesses_member_read on public.drawing_guesses;
create policy drawing_guesses_member_read on public.drawing_guesses
for select to authenticated using (public.is_room_member(room_id));

drop policy if exists drawing_strokes_member_read on public.drawing_strokes;
create policy drawing_strokes_member_read on public.drawing_strokes
for select to authenticated using (public.is_room_member(room_id));
-- Word bank and private words intentionally have no client-readable policies.

insert into public.drawing_word_bank(category,word,difficulty) values
('Hayvan','Kedi','easy'),('Hayvan','Köpek','easy'),('Hayvan','Fil','easy'),
('Hayvan','Zürafa','easy'),('Hayvan','Penguen','easy'),('Hayvan','Ahtapot','medium'),
('Hayvan','Kelebek','easy'),('Hayvan','Timsah','medium'),('Hayvan','Kirpi','medium'),
('Yiyecek','Pizza','easy'),('Yiyecek','Hamburger','easy'),('Yiyecek','Dondurma','easy'),
('Yiyecek','Karpuz','easy'),('Yiyecek','Lahmacun','medium'),('Yiyecek','Baklava','medium'),
('Yiyecek','Simit','easy'),('Yiyecek','Patlamış mısır','medium'),('Yiyecek','Çilek','easy'),
('Eşya','Şemsiye','easy'),('Eşya','Diş fırçası','easy'),('Eşya','Buzdolabı','medium'),
('Eşya','Valiz','easy'),('Eşya','Gözlük','easy'),('Eşya','Masa lambası','medium'),
('Eşya','Çamaşır makinesi','medium'),('Eşya','Anahtar','easy'),('Eşya','Saat','easy'),
('Ulaşım','Bisiklet','easy'),('Ulaşım','Uçak','easy'),('Ulaşım','Denizaltı','medium'),
('Ulaşım','Tramvay','medium'),('Ulaşım','Helikopter','medium'),('Ulaşım','Roket','easy'),
('Meslek','Doktor','easy'),('Meslek','İtfaiyeci','medium'),('Meslek','Astronot','medium'),
('Meslek','Aşçı','easy'),('Meslek','Öğretmen','easy'),('Meslek','Fotoğrafçı','medium'),
('Spor','Basketbol','easy'),('Spor','Futbol','easy'),('Spor','Tenis','easy'),
('Spor','Kayak','medium'),('Spor','Bowling','medium'),('Spor','Yüzme','easy'),
('Doğa','Gökkuşağı','easy'),('Doğa','Volkan','medium'),('Doğa','Şelale','medium'),
('Doğa','Kardan adam','easy'),('Doğa','Güneş','easy'),('Doğa','Yıldırım','medium'),
('Günlük Hayat','Dişçi','medium'),('Günlük Hayat','Doğum günü pastası','medium'),
('Günlük Hayat','Asansör','medium'),('Günlük Hayat','Çadır','easy'),
('Teknoloji','Bilgisayar','easy'),('Teknoloji','Klavye','easy'),('Teknoloji','Drone','medium'),
('Teknoloji','Robot','easy'),('Teknoloji','Kulaklık','easy'),('Teknoloji','Televizyon','easy')
on conflict (category,word) do nothing;

create or replace function public.start_pictionary_game(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms%rowtype;
  v_ids uuid[];
  v_count integer;
  v_word public.drawing_word_bank%rowtype;
  v_first uuid;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  select * into v_room from public.rooms where id=p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> auth.uid() then raise exception 'host_only'; end if;
  if v_room.game_key <> 'pictionary' then raise exception 'wrong_game'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;

  select array_agg(user_id order by joined_at), count(*) into v_ids,v_count
  from public.room_players where room_id=p_room_id;
  if v_count < 2 then raise exception 'need_two_players'; end if;
  if v_count > 8 or v_room.max_players > 8 then raise exception 'pictionary_max_eight_players'; end if;

  select * into v_word from public.drawing_word_bank order by random() limit 1;
  if v_word.id is null then raise exception 'drawing_word_bank_empty'; end if;
  v_first := v_ids[1];

  delete from public.drawing_private_words where room_id=p_room_id;
  delete from public.drawing_scores where room_id=p_room_id;
  delete from public.drawing_guesses where room_id=p_room_id;
  delete from public.drawing_strokes where room_id=p_room_id;
  insert into public.drawing_scores(room_id,user_id,score)
  select p_room_id, player_id, 0 from unnest(v_ids) as player_id;

  insert into public.drawing_private_words(room_id,turn_number,user_id,word_id)
  values(p_room_id,1,v_first,v_word.id);

  insert into public.game_sessions(room_id,game_key,state,current_round,started_at)
  values(p_room_id,'pictionary',jsonb_build_object(
    'phase','playing','player_order',to_jsonb(v_ids),'turn_index',0,
    'current_drawer_id',v_first,'turn_number',1,'max_turns',v_count,
    'turn_seconds',60,'turn_started_at',now(),
    'turn_ends_at',now()+interval '60 seconds','guessed_user_ids','[]'::jsonb
  ),1,now())
  on conflict(room_id) do update set game_key='pictionary',state=excluded.state,
    current_round=1,started_at=now(),updated_at=now();
  update public.rooms set status='playing' where id=p_room_id;
end; $$;

create or replace function public.get_my_pictionary_state(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  me uuid := auth.uid();
  v_word text;
  v_players jsonb;
  v_scores jsonb;
  v_strokes jsonb;
  v_guesses jsonb;
begin
  if me is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='pictionary';
  if not found then raise exception 'pictionary_session_not_found'; end if;

  if s.state->>'current_drawer_id'=me::text then
    select w.word into v_word
    from public.drawing_private_words p join public.drawing_word_bank w on w.id=p.word_id
    where p.room_id=p_room_id and p.turn_number=(s.state->>'turn_number')::integer
      and p.user_id=me;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',rp.user_id,'display_name',rp.display_name,
    'is_connected',rp.is_connected and rp.last_seen_at >= now()-interval '60 seconds'
  ) order by rp.joined_at),'[]'::jsonb)
  into v_players from public.room_players rp where rp.room_id=p_room_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',ds.user_id,'score',ds.score,'correct_guesses',ds.correct_guesses,
    'display_name',rp.display_name
  ) order by ds.score desc,rp.joined_at),'[]'::jsonb)
  into v_scores from public.drawing_scores ds
  join public.room_players rp on rp.room_id=ds.room_id and rp.user_id=ds.user_id
  where ds.room_id=p_room_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',id,'points',points,'color',color,'stroke_width',stroke_width,'is_eraser',is_eraser
  ) order by id),'[]'::jsonb)
  into v_strokes from public.drawing_strokes
  where room_id=p_room_id and turn_number=(s.state->>'turn_number')::integer;

  select coalesce(jsonb_agg(jsonb_build_object(
    'display_name',rp.display_name,'is_correct',g.is_correct,
    'points_awarded',g.points_awarded,'created_at',g.created_at
  ) order by g.created_at),'[]'::jsonb)
  into v_guesses from public.drawing_guesses g
  join public.room_players rp on rp.room_id=g.room_id and rp.user_id=g.user_id
  where g.room_id=p_room_id and g.turn_number=(s.state->>'turn_number')::integer;

  return jsonb_build_object(
    'my_user_id',me,'phase',s.state->>'phase',
    'current_drawer_id',s.state->>'current_drawer_id',
    'turn_number',(s.state->>'turn_number')::integer,
    'max_turns',(s.state->>'max_turns')::integer,
    'turn_started_at',s.state->>'turn_started_at',
    'turn_ends_at',s.state->>'turn_ends_at',
    'guessed_user_ids',s.state->'guessed_user_ids',
    'my_word',v_word,'players',v_players,'scores',v_scores,
    'strokes',v_strokes,'guesses',v_guesses
  );
end; $$;

create or replace function public.save_pictionary_stroke(
  p_room_id uuid,p_points jsonb,p_color text,p_width numeric,p_is_eraser boolean default false
) returns bigint language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  v_id bigint;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='pictionary' for update;
  if not found or s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
  if s.state->>'current_drawer_id'<>auth.uid()::text then raise exception 'drawer_only'; end if;
  if now()>(s.state->>'turn_ends_at')::timestamptz then raise exception 'turn_expired'; end if;
  if jsonb_typeof(p_points)<>'array' or jsonb_array_length(p_points) not between 1 and 4000 then raise exception 'invalid_stroke_points'; end if;
  if p_color !~ '^#[0-9A-Fa-f]{6}$' or p_width<1 or p_width>32 then
    raise exception 'invalid_stroke_style';
  end if;
  insert into public.drawing_strokes(room_id,turn_number,user_id,points,color,stroke_width,is_eraser)
  values(p_room_id,(s.state->>'turn_number')::integer,auth.uid(),p_points,p_color,p_width,p_is_eraser)
  returning id into v_id;
  return v_id;
end; $$;

create or replace function public.clear_pictionary_canvas(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.game_sessions%rowtype;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='pictionary' for update;
  if not found or s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
  if s.state->>'current_drawer_id'<>auth.uid()::text then raise exception 'drawer_only'; end if;
  delete from public.drawing_strokes where room_id=p_room_id and turn_number=(s.state->>'turn_number')::integer;
end; $$;

create or replace function public.undo_pictionary_stroke(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.game_sessions%rowtype;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='pictionary' for update;
  if not found or s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
  if s.state->>'current_drawer_id'<>auth.uid()::text then raise exception 'drawer_only'; end if;
  delete from public.drawing_strokes where id=(
    select id from public.drawing_strokes
    where room_id=p_room_id and turn_number=(s.state->>'turn_number')::integer
    order by id desc limit 1
  );
end; $$;

create or replace function public.submit_pictionary_guess(p_room_id uuid,p_guess text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  v_word text;
  v_guess_norm text;
  v_word_norm text;
  v_elapsed integer;
  v_points integer;
  v_already boolean;
  v_all_guessed boolean;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  if char_length(trim(coalesce(p_guess,'')))<1 or char_length(p_guess)>80 then raise exception 'invalid_guess';
  end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='pictionary' for update;
  if not found or s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
  if s.state->>'current_drawer_id'=auth.uid()::text then raise exception 'drawer_cannot_guess'; end if;
  if now()>(s.state->>'turn_ends_at')::timestamptz then raise exception 'turn_expired'; end if;
  if exists(select 1 from public.drawing_guesses where room_id=p_room_id
    and turn_number=(s.state->>'turn_number')::integer and user_id=auth.uid() and is_correct) then
    raise exception 'already_guessed';
  end if;
  if exists(select 1 from public.drawing_guesses where room_id=p_room_id
    and turn_number=(s.state->>'turn_number')::integer and user_id=auth.uid()
    and created_at>now()-interval '1 second') then raise exception 'guess_rate_limited'; end if;

  select w.word into v_word from public.drawing_private_words p
  join public.drawing_word_bank w on w.id=p.word_id
  where p.room_id=p_room_id and p.turn_number=(s.state->>'turn_number')::integer;
  if v_word is null then raise exception 'pictionary_secret_word_missing'; end if;

  v_guess_norm:=regexp_replace(translate(lower(trim(p_guess)),'İIıŞşĞğÜüÖöÇç','iiissgguuoocc'),'[^a-z0-9]','','g');
  v_word_norm:=regexp_replace(translate(lower(trim(v_word)),'İIıŞşĞğÜüÖöÇç','iiissgguuoocc'),'[^a-z0-9]','','g');
  v_guess_norm:=replace(v_guess_norm,' ','');
  v_word_norm:=replace(v_word_norm,' ','');
  if v_guess_norm<>v_word_norm then
    insert into public.drawing_guesses(room_id,turn_number,user_id,guess,is_correct,points_awarded)
    values(p_room_id,(s.state->>'turn_number')::integer,auth.uid(),trim(p_guess),false,0);
    return jsonb_build_object('correct',false,'points',0);
  end if;

  v_elapsed:=greatest(0,floor(extract(epoch from (now()-(s.state->>'turn_started_at')::timestamptz)))::integer);
  v_points:=case when v_elapsed<=10 then 15 when v_elapsed<=20 then 13
    when v_elapsed<=30 then 11 when v_elapsed<=40 then 9
    when v_elapsed<=50 then 7 else 5 end;

  insert into public.drawing_guesses(room_id,turn_number,user_id,guess,is_correct,points_awarded)
  values(p_room_id,(s.state->>'turn_number')::integer,auth.uid(),trim(p_guess),true,v_points);
  update public.drawing_scores set score=score+v_points,correct_guesses=correct_guesses+1
    where room_id=p_room_id and user_id=auth.uid();
  update public.drawing_scores set score=score+5
    where room_id=p_room_id and user_id=(s.state->>'current_drawer_id')::uuid;
  update public.game_sessions set state=jsonb_set(state,'{guessed_user_ids}',
    coalesce(state->'guessed_user_ids','[]'::jsonb)||jsonb_build_array(auth.uid()::text),true),
    updated_at=now() where room_id=p_room_id;

  select not exists(
    select 1 from public.room_players rp
    where rp.room_id=p_room_id and rp.user_id<>(s.state->>'current_drawer_id')::uuid
      and rp.is_connected and rp.last_seen_at>=now()-interval '60 seconds'
      and not exists(select 1 from public.drawing_guesses g where g.room_id=p_room_id
        and g.turn_number=(s.state->>'turn_number')::integer and g.user_id=rp.user_id and g.is_correct)
  ) into v_all_guessed;

  return jsonb_build_object('correct',true,'points',v_points,'drawer_points',5,
    'all_guessed',v_all_guessed);
end; $$;

create or replace function public.finish_pictionary_turn(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  ids text[];
  idx integer;
  next_id uuid;
  next_word public.drawing_word_bank%rowtype;
  next_turn integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='pictionary' for update;
  if not found then raise exception 'pictionary_session_not_found'; end if;
  if s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;

  if now()<(s.state->>'turn_ends_at')::timestamptz
    and not exists(select 1 from public.room_players rp
      where rp.room_id=p_room_id and rp.user_id<>(s.state->>'current_drawer_id')::uuid
      and rp.is_connected and rp.last_seen_at>=now()-interval '60 seconds'
      and not exists(select 1 from public.drawing_guesses g where g.room_id=p_room_id
        and g.turn_number=(s.state->>'turn_number')::integer and g.user_id=rp.user_id and g.is_correct))
  then raise exception 'turn_not_finished'; end if;

  ids:=array(select jsonb_array_elements_text(s.state->'player_order'));
  next_turn:=(s.state->>'turn_number')::integer+1;
  if next_turn>(s.state->>'max_turns')::integer then
    update public.game_sessions set state=state||jsonb_build_object('phase','finished','turn_ends_at',now()),
      updated_at=now() where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  idx:=next_turn-1;
  next_id:=ids[idx+1]::uuid;
  select * into next_word from public.drawing_word_bank w
  where not exists(select 1 from public.drawing_private_words p
    where p.room_id=p_room_id and p.word_id=w.id)
  order by random() limit 1;
  if next_word.id is null then
    select * into next_word from public.drawing_word_bank order by random() limit 1;
  end if;

  insert into public.drawing_private_words(room_id,turn_number,user_id,word_id)
  values(p_room_id,next_turn,next_id,next_word.id);
  update public.game_sessions set state=state||jsonb_build_object(
    'turn_index',idx,'current_drawer_id',next_id,'turn_number',next_turn,
    'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds',
    'guessed_user_ids','[]'::jsonb
  ),current_round=next_turn,updated_at=now() where room_id=p_room_id;
end; $$;

create or replace function public.advance_expired_pictionary_turns()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_session public.game_sessions%rowtype;
  v_ids text[];
  v_next integer;
  v_next_word public.drawing_word_bank%rowtype;
  v_next_id uuid;
  v_processed integer:=0;
begin
  for v_session in
    select gs.* from public.game_sessions gs
    where gs.game_key='pictionary' and gs.state->>'phase'='playing'
      and (gs.state->>'turn_ends_at')::timestamptz<=now()
    order by (gs.state->>'turn_ends_at')::timestamptz
    limit 100 for update of gs skip locked
  loop
    v_ids:=array(select jsonb_array_elements_text(v_session.state->'player_order'));
    v_next:=(v_session.state->>'turn_number')::integer+1;
    if v_next>(v_session.state->>'max_turns')::integer then
      update public.game_sessions set state=state||jsonb_build_object('phase','finished','turn_ends_at',now()),
        updated_at=now() where room_id=v_session.room_id;
      update public.rooms set status='finished' where id=v_session.room_id;
    else
      v_next_id:=v_ids[v_next]::uuid;
      select * into v_next_word from public.drawing_word_bank w
      where not exists(select 1 from public.drawing_private_words p
        where p.room_id=v_session.room_id and p.word_id=w.id)
      order by random() limit 1;
      if v_next_word.id is null then
        select * into v_next_word from public.drawing_word_bank order by random() limit 1;
      end if;
      insert into public.drawing_private_words(room_id,turn_number,user_id,word_id)
      values(v_session.room_id,v_next,v_next_id,v_next_word.id);
      update public.game_sessions set state=state||jsonb_build_object(
        'turn_index',v_next-1,'current_drawer_id',v_next_id,'turn_number',v_next,
        'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds',
        'guessed_user_ids','[]'::jsonb
      ),current_round=v_next,updated_at=now() where room_id=v_session.room_id;
    end if;
    v_processed:=v_processed+1;
  end loop;
  return v_processed;
end; $$;

revoke all on function public.start_pictionary_game(uuid) from public;
revoke all on function public.get_my_pictionary_state(uuid) from public;
revoke all on function public.save_pictionary_stroke(uuid,jsonb,text,numeric,boolean) from public;
revoke all on function public.clear_pictionary_canvas(uuid) from public;
revoke all on function public.undo_pictionary_stroke(uuid) from public;
revoke all on function public.submit_pictionary_guess(uuid,text) from public;
revoke all on function public.finish_pictionary_turn(uuid) from public;
revoke all on function public.advance_expired_pictionary_turns() from public,anon,authenticated;

grant execute on function public.start_pictionary_game(uuid) to authenticated;
grant execute on function public.get_my_pictionary_state(uuid) to authenticated;
grant execute on function public.save_pictionary_stroke(uuid,jsonb,text,numeric,boolean) to authenticated;
grant execute on function public.clear_pictionary_canvas(uuid) to authenticated;
grant execute on function public.undo_pictionary_stroke(uuid) to authenticated;
grant execute on function public.submit_pictionary_guess(uuid,text) to authenticated;
grant execute on function public.finish_pictionary_turn(uuid) to authenticated;

-- Turn expiry is advanced by connected clients through finish_pictionary_turn.
-- pg_cron uses minute-based schedules on common Supabase installations, so do
-- not install or schedule a sub-minute job from this migration.

do $$
begin
  alter publication supabase_realtime add table public.drawing_strokes;
exception when duplicate_object then null;
end $$;
do $$ begin
  alter publication supabase_realtime add table public.drawing_scores;
exception when duplicate_object then null;
end $$;
do $$ begin
  alter publication supabase_realtime add table public.drawing_guesses;
exception when duplicate_object then null;
end $$;

-- Keep the shared room-creation RPC compatible with the new game key and
-- enforce the Pictionary-specific 2-8 player limit on the server.
create or replace function public.create_room(
  p_code text,p_game_key text,p_max_players integer,p_display_name text
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_user_id uuid:=auth.uid();
  v_room_id uuid;
begin
  if v_user_id is null then raise exception 'authentication_required'; end if;
  if p_code !~ '^[A-Z0-9]{6}$' then raise exception 'invalid_room_code'; end if;
  if p_game_key not in ('quick_quiz','undercover','charades','pictionary') then raise exception 'invalid_game'; end if;
  if p_max_players<2 or p_max_players>20 then raise exception 'invalid_player_limit'; end if;
  if p_game_key='pictionary' and p_max_players>8 then raise exception 'pictionary_max_eight_players'; end if;
  if char_length(trim(p_display_name))<1 or char_length(trim(p_display_name))>16 then raise exception 'invalid_display_name'; end if;
  insert into public.rooms(code,host_id,game_key,max_players)
  values(p_code,v_user_id,p_game_key,p_max_players) returning id into v_room_id;
  insert into public.room_players(room_id,user_id,display_name,is_host)
  values(v_room_id,v_user_id,trim(p_display_name),true);
  return v_room_id;
end; $$;
revoke all on function public.create_room(text,text,integer,text) from public, anon;
grant execute on function public.create_room(text,text,integer,text) to authenticated;


-- 0028_pictionary_turn_idempotency.sql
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
