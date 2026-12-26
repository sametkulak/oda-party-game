-- Nargile Atölyesi: competitive, non-consumption equipment assembly and hygiene challenge.
alter table public.rooms drop constraint if exists rooms_game_key_check;
alter table public.rooms add constraint rooms_game_key_check
  check (game_key in ('quick_quiz','undercover','charades','nargile_race'));
alter table public.game_sessions drop constraint if exists game_sessions_game_key_check;
alter table public.game_sessions add constraint game_sessions_game_key_check
  check (game_key in ('quick_quiz','undercover','charades','nargile_race'));

create or replace function public.create_room(
  p_code text,p_game_key text,p_max_players integer,p_display_name text
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_user_id uuid:=auth.uid(); v_room_id uuid;
begin
 if v_user_id is null then raise exception 'authentication_required'; end if;
 if p_code !~ '^[A-Z0-9]{6}$' then raise exception 'invalid_room_code'; end if;
 if p_game_key not in ('quick_quiz','undercover','charades','nargile_race') then raise exception 'invalid_game'; end if;
 if p_max_players<2 or p_max_players>20 then raise exception 'invalid_player_limit'; end if;
 if char_length(trim(p_display_name))<1 or char_length(trim(p_display_name))>16 then raise exception 'invalid_display_name'; end if;
 insert into public.rooms(code,host_id,game_key,max_players) values(p_code,v_user_id,p_game_key,p_max_players) returning id into v_room_id;
 insert into public.room_players(room_id,user_id,display_name,is_host) values(v_room_id,v_user_id,trim(p_display_name),true);
 return v_room_id;
end; $$;

create table if not exists public.nargile_race_attempts(
 room_id uuid not null references public.rooms(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 step_index integer not null default 0 check(step_index between 0 and 6),
 score integer not null default 0,
 started_at timestamptz not null default now(),
 completed_at timestamptz,
 primary key(room_id,user_id)
);
alter table public.nargile_race_attempts enable row level security;
create policy "room members can read nargile race results"
on public.nargile_race_attempts for select to authenticated
using (public.is_room_member(room_id));

create or replace function public.start_nargile_race(p_room_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.rooms%rowtype; n integer;
begin
 if auth.uid() is null then raise exception 'authentication_required'; end if;
 select * into r from public.rooms where id=p_room_id for update;
 if not found then raise exception 'room_not_found'; end if;
 if r.host_id<>auth.uid() then raise exception 'host_only'; end if;
 if r.game_key<>'nargile_race' or r.status<>'waiting' then raise exception 'room_not_waiting'; end if;
 select count(*) into n from public.room_players where room_id=p_room_id;
 if n<2 then raise exception 'need_two_players'; end if;
 delete from public.nargile_race_attempts where room_id=p_room_id;
 insert into public.nargile_race_attempts(room_id,user_id)
 select p_room_id,user_id from public.room_players where room_id=p_room_id;
 insert into public.game_sessions(room_id,game_key,state,current_round,started_at)
 values(p_room_id,'nargile_race',jsonb_build_object('phase','playing','step_count',6),1,now())
 on conflict(room_id) do update set game_key='nargile_race',state=excluded.state,current_round=1,started_at=now(),updated_at=now();
 update public.rooms set status='playing' where id=p_room_id;
end; $$;

create or replace function public.submit_nargile_race_step(p_room_id uuid,p_step_index integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.nargile_race_attempts%rowtype; p integer;
begin
 if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
 select * into a from public.nargile_race_attempts where room_id=p_room_id and user_id=auth.uid() for update;
 if not found then raise exception 'race_attempt_not_found'; end if;
 if a.completed_at is not null then raise exception 'race_already_completed'; end if;
 if p_step_index<>a.step_index then raise exception 'wrong_step_order'; end if;
 p:=case when p_step_index between 0 and 5 then 100 else 0 end;
 update public.nargile_race_attempts
 set step_index=step_index+1,score=score+p,
     completed_at=case when step_index+1=6 then now() else null end
 where room_id=p_room_id and user_id=auth.uid()
 returning * into a;
 return jsonb_build_object('step_index',a.step_index,'score',a.score,'completed',a.completed_at is not null);
end; $$;

create or replace function public.get_nargile_race_state(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare result jsonb;
begin
 if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'user_id',a.user_id,'display_name',rp.display_name,'step_index',a.step_index,
   'score',a.score,'completed',a.completed_at is not null,'elapsed_seconds',
   case when a.completed_at is null then null else extract(epoch from (a.completed_at-a.started_at))::integer end
 ) order by a.step_index desc,a.score desc,a.completed_at asc nulls last),'[]'::jsonb)
 into result
 from public.nargile_race_attempts a join public.room_players rp
 on rp.room_id=a.room_id and rp.user_id=a.user_id where a.room_id=p_room_id;
 return jsonb_build_object('players',result,'my_user_id',auth.uid());
end; $$;

revoke all on function public.start_nargile_race(uuid) from public,anon;
grant execute on function public.start_nargile_race(uuid) to authenticated;
revoke all on function public.submit_nargile_race_step(uuid,integer) from public,anon;
grant execute on function public.submit_nargile_race_step(uuid,integer) to authenticated;
revoke all on function public.get_nargile_race_state(uuid) from public,anon;
grant execute on function public.get_nargile_race_state(uuid) to authenticated;
