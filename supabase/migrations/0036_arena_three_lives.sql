-- ODA Arena: three lives per player, server-authoritative damage cooldown.
alter table public.arena_players
  add column if not exists lives smallint not null default 3
    check (lives between 0 and 3),
  add column if not exists last_hit_at timestamptz;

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
    'seed',coalesce((gs.state->>'seed')::bigint,2317),
    'winner_user_id',gs.state->>'winner_user_id',
    'players',coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id',ap.user_id,
        'display_name',rp.display_name,
        'spawn_x',ap.spawn_x,
        'spawn_y',ap.spawn_y,
        'color_index',ap.color_index,
        'lives',ap.lives,
        'is_eliminated',ap.is_eliminated,
        'elimination_reason',ap.elimination_reason,
        'eliminated_at',ap.eliminated_at,
        'is_connected',coalesce(rp.is_connected,false)
          and rp.last_seen_at >= now()-interval '60 seconds'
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
  v_changed integer := 0;
  v_lives integer;
  v_eliminated boolean;
  v_disconnect boolean := coalesce(p_reason,'') = 'Bağlantısı kesildi';
  v_next_lives integer;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;

  select * into v_room from public.rooms where id=p_room_id for update;
  if not found or v_room.game_key <> 'arena' then raise exception 'arena_session_not_found'; end if;
  if v_room.host_id <> auth.uid() then raise exception 'host_only'; end if;
  if v_room.status <> 'playing' then raise exception 'arena_not_playing'; end if;

  select lives into v_lives
  from public.arena_players
  where room_id=p_room_id and user_id=p_target_id and not is_eliminated
    and (
      v_disconnect
      or last_hit_at is null
      or last_hit_at <= clock_timestamp()-interval '2500 milliseconds'
    )
  for update;

  if found then
    v_next_lives := case when v_disconnect then 0 else greatest(v_lives-1,0) end;
    update public.arena_players
    set lives = v_next_lives,
        last_hit_at = clock_timestamp(),
        is_eliminated = (v_next_lives = 0),
        elimination_reason = case
          when v_next_lives = 0 then left(coalesce(p_reason,'elendi'),40)
          else elimination_reason
        end,
        eliminated_at = case
          when v_next_lives = 0 then clock_timestamp()
          else eliminated_at
        end
    where room_id=p_room_id and user_id=p_target_id and not is_eliminated;
    get diagnostics v_changed = row_count;
  end if;

  select lives, is_eliminated into v_lives, v_eliminated
  from public.arena_players
  where room_id=p_room_id and user_id=p_target_id;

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
    'lives_remaining',coalesce(v_lives,0),
    'is_eliminated',coalesce(v_eliminated,true),
    'alive_players',v_alive,
    'winner_user_id',v_winner,
    'phase',case when v_alive <= 1 then 'results' else 'playing' end
  );
end;
$$;
