-- Keep Arena synchronized with room presence and return connectivity per player.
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
