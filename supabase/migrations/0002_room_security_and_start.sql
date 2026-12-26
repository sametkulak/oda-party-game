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
