-- ODA Arena: real-time 2D survival party game (2-8 players).

alter table public.rooms drop constraint if exists rooms_game_key_check;
alter table public.rooms add constraint rooms_game_key_check
  check (game_key in ('quick_quiz','undercover','charades','pictionary','arena'));

alter table public.game_sessions drop constraint if exists game_sessions_game_key_check;
alter table public.game_sessions add constraint game_sessions_game_key_check
  check (game_key in ('quick_quiz','undercover','charades','pictionary','arena'));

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
  if v_user_id is null then raise exception 'authentication_required'; end if;
  if p_code !~ '^[A-Z0-9]{6}$' then raise exception 'invalid_room_code'; end if;
  if p_game_key not in ('quick_quiz','undercover','charades','pictionary','arena') then
    raise exception 'invalid_game';
  end if;
  if p_max_players < 2 or p_max_players > 20 then raise exception 'invalid_player_limit'; end if;
  if p_game_key = 'arena' and p_max_players > 8 then raise exception 'arena_max_eight_players'; end if;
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

create table if not exists public.arena_players (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  spawn_x real not null default 0.5 check (spawn_x between 0 and 1),
  spawn_y real not null default 0.5 check (spawn_y between 0 and 1),
  color_index smallint not null default 0 check (color_index between 0 and 7),
  is_eliminated boolean not null default false,
  elimination_reason text,
  eliminated_at timestamptz,
  primary key (room_id, user_id)
);

create index if not exists arena_players_room_alive_idx
  on public.arena_players(room_id, is_eliminated);

alter table public.arena_players enable row level security;
drop policy if exists arena_players_member_read on public.arena_players;
create policy arena_players_member_read on public.arena_players
for select to authenticated
using (public.is_room_member(room_id));

create or replace function public.start_arena_game(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_count integer;
  v_started_at timestamptz := clock_timestamp();
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> auth.uid() then raise exception 'host_only'; end if;
  if v_room.game_key <> 'arena' then raise exception 'wrong_game'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;

  select count(*) into v_count from public.room_players where room_id = p_room_id;
  if v_count < 2 then raise exception 'need_two_players'; end if;
  if v_count > 8 or v_room.max_players > 8 then raise exception 'arena_max_eight_players'; end if;

  delete from public.arena_players where room_id = p_room_id;
  insert into public.arena_players(room_id,user_id,spawn_x,spawn_y,color_index)
  select
    p_room_id,
    ranked.user_id,
    (0.5 + 0.29 * cos(2 * pi() * ranked.player_index / ranked.player_count))::real,
    (0.5 + 0.29 * sin(2 * pi() * ranked.player_index / ranked.player_count))::real,
    (ranked.player_index % 8)::smallint
  from (
    select
      rp.user_id,
      (row_number() over(order by rp.joined_at) - 1)::integer as player_index,
      count(*) over()::integer as player_count
    from public.room_players rp
    where rp.room_id = p_room_id
  ) ranked;

  insert into public.game_sessions(room_id,game_key,state,current_round,started_at)
  values (
    p_room_id,
    'arena',
    jsonb_build_object(
      'phase','playing',
      'started_at',v_started_at,
      'duration_seconds',120,
      'winner_user_id',null,
      'seed',floor(random()*2147483647)::bigint
    ),
    1,
    v_started_at
  )
  on conflict(room_id) do update
    set game_key='arena',state=excluded.state,current_round=1,
        started_at=excluded.started_at,updated_at=now();

  update public.rooms set status='playing' where id=p_room_id;
end;
$$;

create or replace function public.get_arena_state(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select jsonb_build_object(
    'my_user_id',auth.uid(),
    'phase',gs.state->>'phase',
    'started_at',gs.started_at,
    'duration_seconds',coalesce((gs.state->>'duration_seconds')::integer,120),
    'winner_user_id',gs.state->>'winner_user_id',
    'players',coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id',ap.user_id,
        'display_name',rp.display_name,
        'spawn_x',ap.spawn_x,
        'spawn_y',ap.spawn_y,
        'color_index',ap.color_index,
        'is_eliminated',ap.is_eliminated,
        'elimination_reason',ap.elimination_reason,
        'eliminated_at',ap.eliminated_at
      ) order by rp.joined_at)
      from public.arena_players ap
      join public.room_players rp on rp.room_id=ap.room_id and rp.user_id=ap.user_id
      where ap.room_id=p_room_id
    ),'[]'::jsonb)
  )
  into v_result
  from public.rooms r
  join public.game_sessions gs on gs.room_id=r.id and gs.game_key='arena'
  where r.id=p_room_id;

  if v_result is null then raise exception 'arena_session_not_found'; end if;
  return v_result;
end;
$$;

create or replace function public.eliminate_arena_player(
  p_room_id uuid,
  p_target_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_alive integer;
  v_winner uuid;
  v_changed integer;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;

  select * into v_room from public.rooms where id=p_room_id for update;
  if not found or v_room.game_key <> 'arena' then raise exception 'arena_session_not_found'; end if;
  if v_room.host_id <> auth.uid() then raise exception 'host_only'; end if;
  if v_room.status <> 'playing' then raise exception 'arena_not_playing'; end if;

  update public.arena_players
  set is_eliminated=true,
      elimination_reason=left(coalesce(p_reason,'elendi'),40),
      eliminated_at=clock_timestamp()
  where room_id=p_room_id and user_id=p_target_id and not is_eliminated;
  get diagnostics v_changed = row_count;

  select count(*) into v_alive
  from public.arena_players where room_id=p_room_id and not is_eliminated;

  if v_alive = 1 then
    select user_id into v_winner
    from public.arena_players where room_id=p_room_id and not is_eliminated limit 1;
    update public.game_sessions
    set state=state || jsonb_build_object(
      'phase','results','winner_user_id',v_winner,'ended_at',clock_timestamp()
    ), updated_at=now()
    where room_id=p_room_id and game_key='arena';
    update public.rooms set status='finished' where id=p_room_id;
  elsif v_alive = 0 then
    update public.game_sessions
    set state=state || jsonb_build_object(
      'phase','results','winner_user_id',null,'ended_at',clock_timestamp()
    ), updated_at=now()
    where room_id=p_room_id and game_key='arena';
    update public.rooms set status='finished' where id=p_room_id;
  end if;

  return jsonb_build_object(
    'changed',v_changed=1,
    'alive_players',v_alive,
    'winner_user_id',v_winner,
    'phase',case when v_alive <= 1 then 'results' else 'playing' end
  );
end;
$$;

create or replace function public.finish_arena_game(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_alive integer;
  v_winner uuid;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  select * into v_room from public.rooms where id=p_room_id for update;
  if not found or v_room.game_key <> 'arena' then raise exception 'arena_session_not_found'; end if;
  if v_room.host_id <> auth.uid() then raise exception 'host_only'; end if;
  if v_room.status <> 'playing' then
    return jsonb_build_object('phase','results');
  end if;

  select count(*) into v_alive from public.arena_players
  where room_id=p_room_id and not is_eliminated;
  if v_alive = 1 then
    select user_id into v_winner from public.arena_players
    where room_id=p_room_id and not is_eliminated limit 1;
  end if;

  update public.game_sessions
  set state=state || jsonb_build_object(
    'phase','results','winner_user_id',v_winner,'ended_at',clock_timestamp()
  ), updated_at=now()
  where room_id=p_room_id and game_key='arena';
  update public.rooms set status='finished' where id=p_room_id;

  return jsonb_build_object('phase','results','winner_user_id',v_winner,'survivors',v_alive);
end;
$$;

revoke all on function public.start_arena_game(uuid) from public;
revoke all on function public.get_arena_state(uuid) from public;
revoke all on function public.eliminate_arena_player(uuid,uuid,text) from public;
revoke all on function public.finish_arena_game(uuid) from public;
grant execute on function public.start_arena_game(uuid) to authenticated;
grant execute on function public.get_arena_state(uuid) to authenticated;
grant execute on function public.eliminate_arena_player(uuid,uuid,text) to authenticated;
grant execute on function public.finish_arena_game(uuid) to authenticated;
grant select on public.arena_players to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime' and schemaname='public' and tablename='arena_players'
  ) then
    alter publication supabase_realtime add table public.arena_players;
  end if;
end $$;
