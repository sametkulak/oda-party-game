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
