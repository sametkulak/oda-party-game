-- Remove the abandoned Nargile Atolyesi feature from the live database.
-- Historical migrations 0018/0019 remain in the repository for migration history;
-- this migration reverses their schema changes for existing installations.

delete from public.rooms where game_key = 'nargile_race';

drop function if exists public.get_nargile_race_state(uuid);
drop function if exists public.submit_nargile_race_step(uuid, integer);
drop function if exists public.start_nargile_race(uuid);
drop table if exists public.nargile_race_attempts cascade;

alter table public.rooms drop constraint if exists rooms_game_key_check;
alter table public.rooms add constraint rooms_game_key_check
  check (game_key in ('quick_quiz', 'undercover', 'charades'));

alter table public.game_sessions drop constraint if exists game_sessions_game_key_check;
alter table public.game_sessions add constraint game_sessions_game_key_check
  check (game_key in ('quick_quiz', 'undercover', 'charades'));

alter table public.rooms drop constraint if exists rooms_max_players_check;
alter table public.rooms add constraint rooms_max_players_check
  check (max_players between 2 and 20);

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

revoke all on function public.create_room(text, text, integer, text) from public, anon;
grant execute on function public.create_room(text, text, integer, text) to authenticated;
