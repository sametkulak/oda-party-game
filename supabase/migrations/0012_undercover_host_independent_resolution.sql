-- Remove the host as a single point of failure for Gizli Kimlik voting.
-- The RPC still locks the room/session and refuses incomplete voting rounds.
create or replace function public.resolve_undercover_voting(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_round integer;
  v_active integer;
  v_votes integer;
  v_top_count integer;
  v_top_targets integer;
  v_eliminated_id uuid;
  v_eliminated_name text;
  v_summary jsonb;
  v_undercover_left integer;
  v_civilian_left integer;
  v_winner text;
  v_result jsonb;
  v_next_state jsonb;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found or v_room.game_key <> 'undercover' then raise exception 'undercover_session_not_found'; end if;
  -- Any room member may resolve after all active votes are submitted.
  if v_room.status <> 'playing' then raise exception 'game_not_active'; end if;

  select * into v_session from public.game_sessions where room_id = p_room_id for update;
  if v_session.state ->> 'phase' <> 'voting' then raise exception 'voting_not_open'; end if;

  v_round := coalesce((v_session.state ->> 'round')::integer, 1);

  -- Players who have missed the presence timeout leave the active game.
  update public.undercover_roles ur
  set is_eliminated = true
  from public.room_players rp
  where ur.room_id = p_room_id
    and rp.room_id = ur.room_id
    and rp.user_id = ur.user_id
    and not ur.is_eliminated
    and (not rp.is_connected or rp.last_seen_at < now() - interval '60 seconds');

  -- Ignore votes cast by disconnected players or votes targeting them.
  delete from public.undercover_votes v
  where v.room_id = p_room_id and v.round_number = v_round
    and (
      exists (
        select 1 from public.undercover_roles ur
        where ur.room_id = p_room_id and ur.user_id = v.voter_id and ur.is_eliminated
      )
      or exists (
        select 1 from public.undercover_roles ur
        where ur.room_id = p_room_id and ur.user_id = v.target_id and ur.is_eliminated
      )
    );

  select count(*) into v_active
  from public.undercover_roles ur
  join public.room_players rp on rp.room_id = ur.room_id and rp.user_id = ur.user_id
  where ur.room_id = p_room_id and not ur.is_eliminated
    and rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds';

  select count(*) into v_votes from public.undercover_votes
  where room_id = p_room_id and round_number = v_round;

  if v_active <= 1 then
    select count(*) filter (where role_key = 'undercover'),
           count(*) filter (where role_key = 'civilian')
    into v_undercover_left, v_civilian_left
    from public.undercover_roles
    where room_id = p_room_id and not is_eliminated;

    v_winner := case
      when v_undercover_left = 0 then 'civilians'
      when v_undercover_left >= v_civilian_left then 'undercover'
      else 'civilians'
    end;
    v_summary := '[]'::jsonb;
    v_result := jsonb_build_object(
      'round', v_round,
      'tied', false,
      'eliminated_user_id', null,
      'eliminated_name', null,
      'vote_summary', v_summary
    );
    v_next_state := v_session.state || jsonb_build_object(
      'last_result', v_result,
      'winner', v_winner,
      'phase', 'results',
      'round', v_round,
      'votes_received', 0
    );
    update public.game_sessions
    set state = v_next_state, updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return jsonb_build_object('winner', v_winner, 'eliminated_name', null, 'tied', false, 'vote_summary', v_summary);
  end if;

  if v_votes < v_active then raise exception 'votes_incomplete'; end if;

  select max(vote_count) into v_top_count
  from (
    select count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally;

  -- Determine whether the highest vote total is tied.
  select count(*) into v_top_targets
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  where vote_count = v_top_count;

  if v_top_targets = 1 then
    select v.target_id, rp.display_name
    into v_eliminated_id, v_eliminated_name
    from public.undercover_votes v
    join public.room_players rp
      on rp.room_id = v.room_id and rp.user_id = v.target_id
    where v.room_id = p_room_id and v.round_number = v_round
    group by v.target_id, rp.display_name
    having count(*) = v_top_count
    limit 1;

    update public.undercover_roles
    set is_eliminated = true
    where room_id = p_room_id and user_id = v_eliminated_id;
  end if;

  select count(*) into v_undercover_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'undercover' and not is_eliminated;

  select count(*) into v_civilian_left
  from public.undercover_roles
  where room_id = p_room_id and role_key = 'civilian' and not is_eliminated;

  if v_undercover_left = 0 then
    v_winner := 'civilians';
  elsif v_undercover_left >= v_civilian_left then
    v_winner := 'undercover';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', tally.target_id,
    'display_name', rp.display_name,
    'votes', tally.vote_count
  ) order by tally.vote_count desc, rp.display_name), '[]'::jsonb)
  into v_summary
  from (
    select target_id, count(*) as vote_count
    from public.undercover_votes
    where room_id = p_room_id and round_number = v_round
    group by target_id
  ) tally
  join public.room_players rp
    on rp.room_id = p_room_id and rp.user_id = tally.target_id;

  v_result := jsonb_build_object(
    'round', v_round,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'eliminated_user_id', v_eliminated_id,
    'eliminated_name', v_eliminated_name,
    'vote_summary', v_summary
  );

  v_next_state := v_session.state || jsonb_build_object(
    'last_result', v_result,
    'winner', v_winner,
    'phase', case when v_winner is null then 'describing' else 'results' end,
    'round', case when v_winner is null then v_round + 1 else v_round end,
    'votes_received', 0
  );

  update public.game_sessions
  set state = v_next_state,
      current_round = case when v_winner is null then v_round + 1 else v_round end,
      updated_at = now()
  where room_id = p_room_id;

  if v_winner is not null then
    update public.rooms set status = 'finished' where id = p_room_id;
  end if;

  return jsonb_build_object(
    'winner', v_winner,
    'eliminated_name', v_eliminated_name,
    'tied', coalesce(v_top_targets, 0) <> 1,
    'vote_summary', v_summary
  );
end;
$$;

revoke all on function public.resolve_undercover_voting(uuid) from public;
grant execute on function public.resolve_undercover_voting(uuid) to authenticated;
