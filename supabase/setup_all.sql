-- ODA database setup: migrations 0001 through 0013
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
