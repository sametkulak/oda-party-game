-- Add a server-validated -1 penalty action for Anlat Bakalım.
create or replace function public.charades_card_action(p_room_id uuid,p_action text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.game_sessions%rowtype;
  c public.charades_deck%rowtype;
  team_no integer;
  score_now integer;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;
  if p_action not in ('correct','skip','wrong') then
    raise exception 'invalid_action';
  end if;

  select * into s
  from public.game_sessions
  where room_id=p_room_id and game_key='charades'
  for update;

  if not found then raise exception 'charades_session_not_found'; end if;
  if s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
  if s.state->>'current_player_id'<>auth.uid()::text then raise exception 'not_your_turn'; end if;
  if now()>(s.state->>'turn_ends_at')::timestamptz then raise exception 'turn_expired'; end if;

  team_no:=(s.state->>'current_team')::integer;

  if p_action='correct' then
    update public.charades_scores
    set score=score+1
    where room_id=p_room_id and team=team_no;

    update public.game_sessions
    set state=jsonb_set(
      state,'{correct_count}',
      to_jsonb(coalesce((state->>'correct_count')::integer,0)+1),true
    ),updated_at=now()
    where room_id=p_room_id;
  elsif p_action='wrong' then
    -- A penalty cannot push a team's score below zero.
    update public.charades_scores
    set score=greatest(score-1,0)
    where room_id=p_room_id and team=team_no;
  end if;

  -- Every action consumes the current card and deals a fresh one.
  select * into c from public.charades_deck order by random() limit 1;
  update public.charades_private_cards
  set target_word=c.target_word,
      forbidden_words=c.forbidden_words,
      category=c.category,
      updated_at=now()
  where room_id=p_room_id and user_id=auth.uid();

  select score into score_now
  from public.charades_scores
  where room_id=p_room_id and team=team_no;

  return jsonb_build_object('team_score',score_now,'action',p_action);
end;
$$;

revoke all on function public.charades_card_action(uuid,text) from public, anon;
grant execute on function public.charades_card_action(uuid,text) to authenticated;
