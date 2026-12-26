-- Allow Nargile Atolyesi to be played solo while keeping other games multiplayer-only.
alter table public.rooms drop constraint if exists rooms_max_players_check;
alter table public.rooms add constraint rooms_max_players_check
  check (
    (game_key = 'nargile_race' and max_players between 1 and 20)
    or
    (game_key <> 'nargile_race' and max_players between 2 and 20)
  );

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
  if p_game_key not in ('quick_quiz', 'undercover', 'charades', 'nargile_race') then
    raise exception 'invalid_game';
  end if;
  if p_game_key = 'nargile_race' then
    if p_max_players < 1 or p_max_players > 20 then
      raise exception 'invalid_player_limit';
    end if;
  elsif p_max_players < 2 or p_max_players > 20 then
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

create or replace function public.start_nargile_race(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.rooms%rowtype;
  n integer;
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  select * into r
  from public.rooms
  where id = p_room_id
  for update;

  if not found then
    raise exception 'room_not_found';
  end if;
  if r.host_id <> auth.uid() then
    raise exception 'host_only';
  end if;
  if r.game_key <> 'nargile_race' or r.status <> 'waiting' then
    raise exception 'room_not_waiting';
  end if;

  select count(*) into n
  from public.room_players
  where room_id = p_room_id;

  if n < 1 then
    raise exception 'need_one_player';
  end if;

  delete from public.nargile_race_attempts where room_id = p_room_id;

  insert into public.nargile_race_attempts(room_id, user_id)
  select p_room_id, user_id
  from public.room_players
  where room_id = p_room_id;

  insert into public.game_sessions(room_id, game_key, state, current_round, started_at)
  values (
    p_room_id,
    'nargile_race',
    jsonb_build_object('phase', 'playing', 'step_count', 6),
    1,
    now()
  )
  on conflict (room_id) do update
  set game_key = 'nargile_race',
      state = excluded.state,
      current_round = 1,
      started_at = now(),
      updated_at = now();

  update public.rooms set status = 'playing' where id = p_room_id;
end;
$$;

revoke all on function public.create_room(text,text,integer,text) from public, anon;
grant execute on function public.create_room(text,text,integer,text) to authenticated;
revoke all on function public.start_nargile_race(uuid) from public, anon;
grant execute on function public.start_nargile_race(uuid) to authenticated;
