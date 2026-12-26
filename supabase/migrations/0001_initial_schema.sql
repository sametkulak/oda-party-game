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
