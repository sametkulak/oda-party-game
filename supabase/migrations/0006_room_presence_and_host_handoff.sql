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
