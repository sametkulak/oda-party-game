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

  select max(vote_count), count(*) filter (where vote_count = max_count)
  into v_top_count, v_top_targets
  from (
    select count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  cross join lateral (select max(vote_count) as max_count) maximum;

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
