-- Skip disconnected players in Anlat Bakalım and finish based on active players.
create or replace function public.get_my_charades_state(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  r public.rooms%rowtype;
  me uuid:=auth.uid();
  players jsonb;
  scores jsonb;
  card jsonb:='null'::jsonb;
begin
  if me is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into r from public.rooms where id=p_room_id;
  if not found or r.game_key<>'charades' then raise exception 'charades_session_not_found'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades';
  if not found then raise exception 'charades_session_not_found'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',rp.user_id,'display_name',rp.display_name,
    'team',case when array_position(array(select jsonb_array_elements_text(s.state->'player_order')),rp.user_id::text)%2=1 then 1 else 2 end,
    'is_connected',(rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds')
  ) order by rp.joined_at),'[]'::jsonb)
  into players from public.room_players rp where rp.room_id=p_room_id;
  select coalesce(jsonb_agg(jsonb_build_object('team',team,'score',score) order by team),'[]'::jsonb)
  into scores from public.charades_scores where room_id=p_room_id;
  if s.state->>'current_player_id'=me::text then
    select jsonb_build_object('target_word',target_word,'forbidden_words',to_jsonb(forbidden_words),'category',category)
    into card from public.charades_private_cards where room_id=p_room_id and user_id=me;
  end if;
  return jsonb_build_object(
    'my_user_id',me,'current_player_id',s.state->>'current_player_id',
    'current_team',(s.state->>'current_team')::integer,
    'phase',s.state->>'phase','turn_ends_at',s.state->>'turn_ends_at','turn_started_at',s.state->>'turn_started_at',
    'turn_seconds',s.state->>'turn_seconds','round_number',s.state->>'round_number',
    'correct_count',s.state->>'correct_count','players',players,'scores',scores,'my_card',card
  );
end; $$;

create or replace function public.finish_charades_turn(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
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
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  if not exists(select 1 from public.rooms where id=p_room_id and host_id=auth.uid()) then raise exception 'host_only'; end if;
  select * into s from public.game_sessions where room_id=p_room_id and game_key='charades' for update;
  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase'='finished' then raise exception 'game_already_finished'; end if;

  ids:=array(select jsonb_array_elements_text(s.state->'player_order'));
  player_total:=coalesce(array_length(ids,1),0);
  if player_total=0 then raise exception 'charades_player_order_empty'; end if;

  select count(*) into active_count
  from public.room_players rp
  where rp.room_id=p_room_id
    and rp.user_id::text = any(ids)
    and rp.is_connected
    and rp.last_seen_at >= now() - interval '60 seconds';

  max_turns:=active_count*2;
  next_turn_count:=coalesce((s.state->>'turn_count')::integer,0)+1;

  if active_count<2 or next_turn_count>=max_turns then
    update public.game_sessions
      set state=state||jsonb_build_object(
        'phase','finished','turn_count',next_turn_count,
        'max_turns',max_turns,'turn_ends_at',now()
      ),
          updated_at=now()
      where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  idx:=coalesce((s.state->>'turn_index')::integer,0);
  next_id:=null;
  for step_no in 1..player_total loop
    idx:=(idx+1)%player_total;
    next_id:=ids[idx+1]::uuid;
    exit when exists(
      select 1 from public.room_players rp
      where rp.room_id=p_room_id and rp.user_id=next_id
        and rp.is_connected
        and rp.last_seen_at >= now() - interval '60 seconds'
    );
    next_id:=null;
  end loop;

  if next_id is null then
    update public.game_sessions
      set state=state||jsonb_build_object(
        'phase','finished','turn_count',next_turn_count,
        'max_turns',max_turns,'turn_ends_at',now()
      ),
          updated_at=now()
      where room_id=p_room_id;
    update public.rooms set status='finished' where id=p_room_id;
    return;
  end if;

  next_team:=case when (idx%2)=0 then 1 else 2 end;
  select * into c from public.charades_deck order by random() limit 1;
  insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category)
  values(p_room_id,next_id,c.target_word,c.forbidden_words,c.category)
  on conflict(room_id,user_id) do update set target_word=excluded.target_word,forbidden_words=excluded.forbidden_words,category=excluded.category,updated_at=now();
  update public.game_sessions set state=state||jsonb_build_object(
    'turn_index',idx,'current_player_id',next_id,'current_team',next_team,
    'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds',
    'turn_count',next_turn_count,'max_turns',max_turns,
    'round_number',(s.state->>'round_number')::integer+1,'correct_count',0
  ),current_round=idx+1,updated_at=now() where room_id=p_room_id;
end; $$;

revoke all on function public.get_my_charades_state(uuid) from public;
revoke all on function public.finish_charades_turn(uuid) from public;
grant execute on function public.get_my_charades_state(uuid) to authenticated;
grant execute on function public.finish_charades_turn(uuid) to authenticated;
