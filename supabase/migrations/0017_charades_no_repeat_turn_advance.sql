-- Keep no-repeat card selection consistent for manual, expired and disconnected-player turn changes.
create or replace function public.advance_charades_turn_internal(p_room_id uuid, p_require_due boolean default false)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.game_sessions%rowtype;
  ids text[];
  idx integer;
  next_id uuid;
  next_team integer;
  c public.charades_deck%rowtype;
  next_turn_count integer;
  active_count integer;
  max_turns integer;
  step_no integer;
  player_total integer;
  used_ids bigint[];
  selected_difficulty text;
begin
  select * into s
  from public.game_sessions
  where room_id = p_room_id and game_key = 'charades'
  for update;

  if not found or s.state->>'phase' = 'finished' then
    return false;
  end if;

  if p_require_due
     and (s.state->>'turn_ends_at')::timestamptz > now()
     and exists (
       select 1 from public.room_players rp
       where rp.room_id = p_room_id
         and rp.user_id = (s.state->>'current_player_id')::uuid
         and rp.is_connected
         and rp.last_seen_at >= now() - interval '60 seconds'
     ) then
    return false;
  end if;

  ids := array(select jsonb_array_elements_text(s.state->'player_order'));
  player_total := coalesce(array_length(ids, 1), 0);

  select count(*) into active_count
  from public.room_players rp
  where rp.room_id = p_room_id
    and rp.user_id::text = any(ids)
    and rp.is_connected
    and rp.last_seen_at >= now() - interval '60 seconds';

  max_turns := active_count * 2;
  next_turn_count := coalesce((s.state->>'turn_count')::integer, 0) + 1;

  if player_total = 0 or active_count < 2 or next_turn_count >= max_turns then
    update public.game_sessions
    set state = state || jsonb_build_object(
      'phase','finished','turn_count',next_turn_count,
      'max_turns',max_turns,'turn_ends_at',now()
    ), updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return true;
  end if;

  idx := coalesce((s.state->>'turn_index')::integer, 0);
  next_id := null;
  for step_no in 1..player_total loop
    idx := (idx + 1) % player_total;
    next_id := ids[idx + 1]::uuid;
    exit when exists (
      select 1 from public.room_players rp
      where rp.room_id = p_room_id and rp.user_id = next_id
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
    );
    next_id := null;
  end loop;

  if next_id is null then
    update public.game_sessions
    set state = state || jsonb_build_object(
      'phase','finished','turn_count',next_turn_count,
      'max_turns',max_turns,'turn_ends_at',now()
    ), updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return true;
  end if;

  used_ids := array(
    select jsonb_array_elements_text(coalesce(s.state->'used_card_ids','[]'::jsonb))::bigint
  );
  selected_difficulty := coalesce(s.state->>'difficulty','mixed');

  select * into c
  from public.charades_deck d
  where (selected_difficulty = 'mixed' or d.difficulty = selected_difficulty)
    and not (d.id = any(used_ids))
  order by random()
  limit 1;

  if c.id is null then
    raise exception 'charades_deck_exhausted';
  end if;

  next_team := case when (idx % 2) = 0 then 1 else 2 end;

  insert into public.charades_private_cards(
    room_id,user_id,target_word,forbidden_words,category
  ) values (
    p_room_id,next_id,c.target_word,c.forbidden_words,c.category
  )
  on conflict (room_id,user_id) do update
  set target_word = excluded.target_word,
      forbidden_words = excluded.forbidden_words,
      category = excluded.category,
      updated_at = now();

  update public.game_sessions
  set state = state || jsonb_build_object(
    'turn_index',idx,
    'current_player_id',next_id,
    'current_team',next_team,
    'turn_started_at',now(),
    'turn_ends_at',now() + interval '60 seconds',
    'turn_count',next_turn_count,
    'max_turns',max_turns,
    'round_number',coalesce((s.state->>'round_number')::integer,0) + 1,
    'correct_count',0,
    'used_card_ids',coalesce(s.state->'used_card_ids','[]'::jsonb) || to_jsonb(c.id)
  ), current_round = idx + 1, updated_at = now()
  where room_id = p_room_id;

  return true;
end;
$$;

create or replace function public.finish_charades_turn(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.game_sessions%rowtype;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into s
  from public.game_sessions
  where room_id = p_room_id and game_key = 'charades';

  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase' = 'finished' then raise exception 'game_already_finished'; end if;

  if not exists (
    select 1 from public.rooms
    where id = p_room_id and host_id = auth.uid()
  ) and (s.state->>'turn_ends_at')::timestamptz > now()
    and exists (
      select 1 from public.room_players rp
      where rp.room_id = p_room_id
        and rp.user_id = (s.state->>'current_player_id')::uuid
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
    ) then
    raise exception 'turn_not_advanceable';
  end if;

  perform public.advance_charades_turn_internal(p_room_id);
end;
$$;

create or replace function public.advance_expired_charades_turns()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  session_row record;
  processed integer := 0;
begin
  for session_row in
    select gs.room_id
    from public.game_sessions gs
    where gs.game_key = 'charades'
      and gs.state->>'phase' = 'playing'
      and (
        (gs.state->>'turn_ends_at')::timestamptz <= now()
        or not exists (
          select 1 from public.room_players rp
          where rp.room_id = gs.room_id
            and rp.user_id = (gs.state->>'current_player_id')::uuid
            and rp.is_connected
            and rp.last_seen_at >= now() - interval '60 seconds'
        )
      )
    order by (gs.state->>'turn_ends_at')::timestamptz
    limit 100
  loop
    if public.advance_charades_turn_internal(session_row.room_id, true) then
      processed := processed + 1;
    end if;
  end loop;
  return processed;
end;
$$;

revoke all on function public.advance_charades_turn_internal(uuid, boolean) from public, anon, authenticated;
revoke all on function public.finish_charades_turn(uuid) from public, anon;
grant execute on function public.finish_charades_turn(uuid) to authenticated;
revoke all on function public.advance_expired_charades_turns() from public, anon, authenticated;
