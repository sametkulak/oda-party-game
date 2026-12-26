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
