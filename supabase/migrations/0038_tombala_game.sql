-- SAKU Tombala: traditional 90-ball game with synchronized calls and automatic claims.
alter table public.rooms drop constraint if exists rooms_game_key_check;
alter table public.rooms
  add constraint rooms_game_key_check
  check (game_key = any (array[
    'quick_quiz'::text,
    'undercover'::text,
    'charades'::text,
    'pictionary'::text,
    'arena'::text,
    'tombala'::text
  ]));

alter table public.game_sessions drop constraint if exists game_sessions_game_key_check;
alter table public.game_sessions
  add constraint game_sessions_game_key_check
  check (game_key = any (array[
    'quick_quiz'::text,
    'undercover'::text,
    'charades'::text,
    'pictionary'::text,
    'arena'::text,
    'tombala'::text
  ]));

create table if not exists public.tombala_cards (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  card jsonb not null,
  created_at timestamptz not null default now(),
  primary key (room_id, user_id),
  constraint tombala_cards_card_shape check (
    jsonb_typeof(card) = 'array' and jsonb_array_length(card) = 3
  )
);

alter table public.tombala_cards enable row level security;
drop policy if exists tombala_cards_read_own on public.tombala_cards;
create policy tombala_cards_read_own
  on public.tombala_cards
  for select
  to authenticated
  using (
    user_id = (select auth.uid())
    and public.is_room_member(room_id)
  );

revoke all on public.tombala_cards from anon;
grant select on public.tombala_cards to authenticated;

-- Every card has 3 rows, 9 number columns and exactly 5 numbers per row.
-- Columns follow traditional ranges: 1-9, 10-19, ... 80-90.
create or replace function public.generate_tombala_card()
returns jsonb
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_grid integer[][] := array_fill(null::integer, array[3,9]);
  v_row_map integer[];
  v_logical_rows integer[];
  v_actual_rows integer[];
  v_values integer[];
  v_low integer;
  v_high integer;
  v_col integer;
  v_index integer;
begin
  select array_agg(row_number order by random())
    into v_row_map
  from unnest(array[1,2,3]) as rows(row_number);

  for v_col in 1..9 loop
    v_low := case when v_col = 1 then 1 else (v_col - 1) * 10 end;
    v_high := case when v_col = 9 then 90 else v_col * 10 - 1 end;

    case v_col
      when 1 then v_logical_rows := array[1,3];
      when 2 then v_logical_rows := array[1,2];
      when 3 then v_logical_rows := array[2,3];
      when 4 then v_logical_rows := array[1,3];
      when 5 then v_logical_rows := array[2];
      when 6 then v_logical_rows := array[1,3];
      when 7 then v_logical_rows := array[2];
      when 8 then v_logical_rows := array[1];
      when 9 then v_logical_rows := array[2,3];
    end case;

    select array_agg(v_row_map[logical_row] order by v_row_map[logical_row])
      into v_actual_rows
    from unnest(v_logical_rows) as selected(logical_row);

    select array_agg(number_value order by number_value)
      into v_values
    from (
      select candidate as number_value
      from generate_series(v_low, v_high) as candidates(candidate)
      order by random()
      limit cardinality(v_actual_rows)
    ) as picked;

    for v_index in 1..cardinality(v_actual_rows) loop
      v_grid[v_actual_rows[v_index]][v_col] := v_values[v_index];
    end loop;
  end loop;

  return to_jsonb(v_grid);
end;
$$;

revoke all on function public.generate_tombala_card() from public, anon, authenticated;

create or replace function public.start_tombala_game(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_user_ids uuid[];
  v_count integer;
  v_user_id uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  select * into v_room
  from public.rooms
  where id = p_room_id
  for update;

  if not found then
    raise exception 'room_not_found';
  end if;
  if v_room.host_id <> auth.uid() then
    raise exception 'host_only';
  end if;
  if v_room.game_key <> 'tombala' then
    raise exception 'wrong_game';
  end if;
  if v_room.status <> 'waiting' then
    raise exception 'room_not_waiting';
  end if;

  select array_agg(user_id order by joined_at), count(*)
    into v_user_ids, v_count
  from public.room_players
  where room_id = p_room_id;

  if v_count < 2 then
    raise exception 'need_two_players';
  end if;

  delete from public.tombala_cards where room_id = p_room_id;
  foreach v_user_id in array v_user_ids loop
    insert into public.tombala_cards(room_id, user_id, card)
    values (p_room_id, v_user_id, public.generate_tombala_card());
  end loop;

  insert into public.game_sessions(room_id, game_key, state, current_round, started_at)
  values (
    p_room_id,
    'tombala',
    jsonb_build_object(
      'phase', 'playing',
      'drawn_numbers', '[]'::jsonb,
      'current_number', null,
      'draw_count', 0,
      'first_chinko_winners', '[]'::jsonb,
      'second_chinko_winners', '[]'::jsonb,
      'tombala_winners', '[]'::jsonb
    ),
    1,
    now()
  )
  on conflict (room_id) do update
    set game_key = excluded.game_key,
        state = excluded.state,
        current_round = 1,
        started_at = now(),
        updated_at = now();

  update public.rooms set status = 'playing' where id = p_room_id;
end;
$$;

create or replace function public.get_tombala_state(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_card jsonb;
  v_players jsonb;
begin
  if auth.uid() is null or not public.is_room_member(p_room_id) then
    raise exception 'room_membership_required';
  end if;

  select * into v_room from public.rooms where id = p_room_id;
  select * into v_session
  from public.game_sessions
  where room_id = p_room_id and game_key = 'tombala';

  if v_session.room_id is null then
    raise exception 'tombala_session_not_found';
  end if;

  select card into v_card
  from public.tombala_cards
  where room_id = p_room_id and user_id = auth.uid();

  if v_card is null then
    raise exception 'tombala_card_not_found';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'user_id', rp.user_id,
        'display_name', rp.display_name,
        'is_host', rp.is_host,
        'is_connected', rp.is_connected and rp.last_seen_at >= now() - interval '60 seconds'
      )
      order by rp.joined_at
    ),
    '[]'::jsonb
  )
  into v_players
  from public.room_players rp
  where rp.room_id = p_room_id;

  return jsonb_build_object(
    'my_user_id', auth.uid(),
    'is_host', v_room.host_id = auth.uid(),
    'phase', v_session.state->>'phase',
    'drawn_numbers', coalesce(v_session.state->'drawn_numbers', '[]'::jsonb),
    'current_number', v_session.state->'current_number',
    'draw_count', coalesce((v_session.state->>'draw_count')::integer, 0),
    'first_chinko_winners', coalesce(v_session.state->'first_chinko_winners', '[]'::jsonb),
    'second_chinko_winners', coalesce(v_session.state->'second_chinko_winners', '[]'::jsonb),
    'tombala_winners', coalesce(v_session.state->'tombala_winners', '[]'::jsonb),
    'players', v_players,
    'my_card', v_card
  );
end;
$$;

create or replace function public.draw_tombala_number(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_drawn integer[];
  v_number integer;
  v_winners jsonb;
  v_first_winners jsonb;
  v_second_winners jsonb;
  v_tombala_winners jsonb;
  v_new_state jsonb;
  v_now timestamptz := clock_timestamp();
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  select * into v_room
  from public.rooms
  where id = p_room_id
  for update;

  if not found or v_room.game_key <> 'tombala' then
    raise exception 'tombala_session_not_found';
  end if;
  if v_room.host_id <> auth.uid() then
    raise exception 'host_only';
  end if;
  if v_room.status <> 'playing' then
    raise exception 'tombala_not_playing';
  end if;

  select * into v_session
  from public.game_sessions
  where room_id = p_room_id and game_key = 'tombala'
  for update;

  if not found or v_session.state->>'phase' <> 'playing' then
    raise exception 'tombala_not_playing';
  end if;

  select coalesce(
    array_agg(value::integer),
    array[]::integer[]
  )
  into v_drawn
  from jsonb_array_elements_text(coalesce(v_session.state->'drawn_numbers', '[]'::jsonb)) as numbers(value);

  select candidate into v_number
  from generate_series(1,90) as candidates(candidate)
  where not (candidate = any(v_drawn))
  order by random()
  limit 1;

  if v_number is null then
    update public.game_sessions
    set state = state || jsonb_build_object('phase','finished','finished_at',v_now),
        updated_at = now()
    where room_id = p_room_id;
    update public.rooms set status = 'finished' where id = p_room_id;
    return jsonb_build_object('phase','finished','draw_count',cardinality(v_drawn));
  end if;

  v_drawn := array_append(v_drawn, v_number);
  v_first_winners := coalesce(v_session.state->'first_chinko_winners', '[]'::jsonb);
  v_second_winners := coalesce(v_session.state->'second_chinko_winners', '[]'::jsonb);
  v_tombala_winners := coalesce(v_session.state->'tombala_winners', '[]'::jsonb);

  if jsonb_array_length(v_first_winners) = 0 then
    with row_progress as (
      select
        tc.user_id,
        count(*) filter (where marked.marked_count = 5)::integer as completed_rows
      from public.tombala_cards tc
      cross join lateral jsonb_array_elements(tc.card) as card_row(row_value)
      cross join lateral (
        select count(*)::integer as marked_count
        from jsonb_array_elements(card_row.row_value) as cell(value)
        where cell.value <> 'null'::jsonb
          and (cell.value #>> '{}')::integer = any(v_drawn)
      ) as marked
      where tc.room_id = p_room_id
      group by tc.user_id
    )
    select coalesce(
      jsonb_agg(
        jsonb_build_object('user_id', rp.user_id, 'display_name', rp.display_name)
        order by rp.joined_at
      ),
      '[]'::jsonb
    )
    into v_winners
    from row_progress progress
    join public.room_players rp
      on rp.room_id = p_room_id and rp.user_id = progress.user_id
    where progress.completed_rows >= 1;

    if jsonb_array_length(v_winners) > 0 then
      v_first_winners := v_winners;
    end if;
  end if;

  if jsonb_array_length(v_first_winners) > 0 and jsonb_array_length(v_second_winners) = 0 then
    with row_progress as (
      select
        tc.user_id,
        count(*) filter (where marked.marked_count = 5)::integer as completed_rows
      from public.tombala_cards tc
      cross join lateral jsonb_array_elements(tc.card) as card_row(row_value)
      cross join lateral (
        select count(*)::integer as marked_count
        from jsonb_array_elements(card_row.row_value) as cell(value)
        where cell.value <> 'null'::jsonb
          and (cell.value #>> '{}')::integer = any(v_drawn)
      ) as marked
      where tc.room_id = p_room_id
      group by tc.user_id
    )
    select coalesce(
      jsonb_agg(
        jsonb_build_object('user_id', rp.user_id, 'display_name', rp.display_name)
        order by rp.joined_at
      ),
      '[]'::jsonb
    )
    into v_winners
    from row_progress progress
    join public.room_players rp
      on rp.room_id = p_room_id and rp.user_id = progress.user_id
    where progress.completed_rows >= 2;

    if jsonb_array_length(v_winners) > 0 then
      v_second_winners := v_winners;
    end if;
  end if;

  if jsonb_array_length(v_second_winners) > 0 and jsonb_array_length(v_tombala_winners) = 0 then
    with row_progress as (
      select
        tc.user_id,
        count(*) filter (where marked.marked_count = 5)::integer as completed_rows
      from public.tombala_cards tc
      cross join lateral jsonb_array_elements(tc.card) as card_row(row_value)
      cross join lateral (
        select count(*)::integer as marked_count
        from jsonb_array_elements(card_row.row_value) as cell(value)
        where cell.value <> 'null'::jsonb
          and (cell.value #>> '{}')::integer = any(v_drawn)
      ) as marked
      where tc.room_id = p_room_id
      group by tc.user_id
    )
    select coalesce(
      jsonb_agg(
        jsonb_build_object('user_id', rp.user_id, 'display_name', rp.display_name)
        order by rp.joined_at
      ),
      '[]'::jsonb
    )
    into v_winners
    from row_progress progress
    join public.room_players rp
      on rp.room_id = p_room_id and rp.user_id = progress.user_id
    where progress.completed_rows = 3;

    if jsonb_array_length(v_winners) > 0 then
      v_tombala_winners := v_winners;
    end if;
  end if;

  v_new_state := v_session.state || jsonb_build_object(
    'drawn_numbers', to_jsonb(v_drawn),
    'current_number', v_number,
    'draw_count', cardinality(v_drawn),
    'last_drawn_at', v_now,
    'first_chinko_winners', v_first_winners,
    'second_chinko_winners', v_second_winners,
    'tombala_winners', v_tombala_winners
  );

  if jsonb_array_length(v_tombala_winners) > 0 then
    v_new_state := v_new_state || jsonb_build_object(
      'phase', 'finished',
      'finished_at', v_now
    );
  end if;

  update public.game_sessions
  set state = v_new_state,
      current_round = cardinality(v_drawn),
      updated_at = now()
  where room_id = p_room_id;

  if jsonb_array_length(v_tombala_winners) > 0 then
    update public.rooms set status = 'finished' where id = p_room_id;
  end if;

  return jsonb_build_object(
    'number', v_number,
    'draw_count', cardinality(v_drawn),
    'phase', v_new_state->>'phase',
    'first_chinko_winners', v_first_winners,
    'second_chinko_winners', v_second_winners,
    'tombala_winners', v_tombala_winners
  );
end;
$$;

revoke all on function public.start_tombala_game(uuid) from public, anon;
revoke all on function public.get_tombala_state(uuid) from public, anon;
revoke all on function public.draw_tombala_number(uuid) from public, anon;
grant execute on function public.start_tombala_game(uuid) to authenticated;
grant execute on function public.get_tombala_state(uuid) to authenticated;
grant execute on function public.draw_tombala_number(uuid) to authenticated;
