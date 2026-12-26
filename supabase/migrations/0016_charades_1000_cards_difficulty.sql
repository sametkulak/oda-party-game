-- ODA Charades: 1,000 distinct prompt cards, difficulty filters, no repeats in one game.
alter table public.charades_deck add column if not exists difficulty text not null default 'easy' check (difficulty in ('easy','medium','hard'));
alter table public.charades_deck add column if not exists source_key text;
create unique index if not exists charades_deck_source_key_uidx on public.charades_deck(source_key) where source_key is not null;
create unique index if not exists charades_deck_target_unique on public.charades_deck(category, target_word);
with nouns(id,category,noun) as (values (1,'Günlük Hayat','Diş fırçası'),
(2,'Günlük Hayat','Çamaşır makinesi'),
(3,'Günlük Hayat','Buzdolabı'),
(4,'Günlük Hayat','Asansör'),
(5,'Günlük Hayat','Ütü'),
(6,'Günlük Hayat','Elektrik süpürgesi'),
(7,'Günlük Hayat','Anahtar'),
(8,'Günlük Hayat','Şemsiye'),
(9,'Günlük Hayat','Valiz'),
(10,'Günlük Hayat','Alarm'),
(11,'Yiyecek','Lahmacun'),
(12,'Yiyecek','Karpuz'),
(13,'Yiyecek','Baklava'),
(14,'Yiyecek','Hamburger'),
(15,'Yiyecek','Makarna'),
(16,'Yiyecek','Turşu'),
(17,'Yiyecek','Dondurma'),
(18,'Yiyecek','Patlamış mısır'),
(19,'Yiyecek','Menemen'),
(20,'Yiyecek','Simit'),
(21,'Hayvan','Zürafa'),
(22,'Hayvan','Penguen'),
(23,'Hayvan','Ahtapot'),
(24,'Hayvan','Bukalemun'),
(25,'Hayvan','Kirpi'),
(26,'Hayvan','Timsah'),
(27,'Hayvan','Deve'),
(28,'Hayvan','Flamingo'),
(29,'Hayvan','Yarasa'),
(30,'Hayvan','Sincap'),
(31,'Meslek','Astronot'),
(32,'Meslek','İtfaiyeci'),
(33,'Meslek','Aşçı'),
(34,'Meslek','Pilot'),
(35,'Meslek','Dedektif'),
(36,'Meslek','Veteriner'),
(37,'Meslek','Arkeolog'),
(38,'Meslek','Terzi'),
(39,'Meslek','Berber'),
(40,'Meslek','Fotoğrafçı'),
(41,'Teknoloji','Klavye'),
(42,'Teknoloji','Drone'),
(43,'Teknoloji','Robot'),
(44,'Teknoloji','Uydu'),
(45,'Teknoloji','Yazıcı'),
(46,'Teknoloji','Kulaklık'),
(47,'Teknoloji','Mikroskop'),
(48,'Teknoloji','Joystick'),
(49,'Teknoloji','Projektör'),
(50,'Teknoloji','Teleskop'),
(51,'Spor','Basketbol'),
(52,'Spor','Kayak'),
(53,'Spor','Maraton'),
(54,'Spor','Tenis raketi'),
(55,'Spor','Dalış tüpü'),
(56,'Spor','Bisiklet'),
(57,'Spor','Kale direği'),
(58,'Spor','Boks eldiveni'),
(59,'Spor','Paten'),
(60,'Spor','Sörf tahtası'),
(61,'Doğa','Gökkuşağı'),
(62,'Doğa','Volkan'),
(63,'Doğa','Şelale'),
(64,'Doğa','Deprem'),
(65,'Doğa','Çığ'),
(66,'Doğa','Kutup ışıkları'),
(67,'Doğa','Mağara'),
(68,'Doğa','Kasırga'),
(69,'Doğa','Çöl'),
(70,'Doğa','Buzul'),
(71,'Ulaşım','Denizaltı'),
(72,'Ulaşım','Tramvay'),
(73,'Ulaşım','Helikopter'),
(74,'Ulaşım','Balon'),
(75,'Ulaşım','Feribot'),
(76,'Ulaşım','Motosiklet'),
(77,'Ulaşım','Traktör'),
(78,'Ulaşım','Karavan'),
(79,'Ulaşım','Teleferik'),
(80,'Ulaşım','Roket'),
(81,'Film ve Eğlence','Korsan'),
(82,'Film ve Eğlence','Sihirbaz'),
(83,'Film ve Eğlence','Palyaço'),
(84,'Film ve Eğlence','Prenses'),
(85,'Film ve Eğlence','Ejderha'),
(86,'Film ve Eğlence','Süper kahraman'),
(87,'Film ve Eğlence','Uzaylı'),
(88,'Film ve Eğlence','Kukla'),
(89,'Film ve Eğlence','Hayalet'),
(90,'Film ve Eğlence','Canavar'),
(91,'Ev ve Eşya','Abajur'),
(92,'Ev ve Eşya','Koltuk'),
(93,'Ev ve Eşya','Halı'),
(94,'Ev ve Eşya','Vazo'),
(95,'Ev ve Eşya','Çalar saat'),
(96,'Ev ve Eşya','Dikiş makinesi'),
(97,'Ev ve Eşya','Merdiven'),
(98,'Ev ve Eşya','Çekmece'),
(99,'Ev ve Eşya','Mum'),
(100,'Ev ve Eşya','Ayna')),
adjectives(idx,adjective,difficulty) as (values (1,'Küçük','easy'),(2,'Dev','easy'),(3,'Eski','easy'),(4,'Yeni','easy'),(5,'Gizemli','medium'),(6,'Tuhaf','medium'),(7,'Sessiz','medium'),(8,'Hızlı','hard'),(9,'Renkli','hard'),(10,'Uçan','hard'))
insert into public.charades_deck(category,target_word,forbidden_words,difficulty,source_key)
select n.category,a.adjective||' '||n.noun,array[n.noun,a.adjective,n.category],a.difficulty,'oda1000:'||n.id||':'||a.idx
from nouns n cross join adjectives a on conflict do nothing;

drop function if exists public.start_charades_game(uuid);
create or replace function public.start_charades_game(p_room_id uuid,p_difficulty text default 'mixed')
returns void language plpgsql security definer set search_path = '' as $$
declare r public.rooms%rowtype; ids uuid[]; n integer; first_id uuid; c public.charades_deck%rowtype;
begin
 if auth.uid() is null then raise exception 'authentication_required'; end if;
 if p_difficulty not in ('mixed','easy','medium','hard') then raise exception 'invalid_difficulty'; end if;
 select * into r from public.rooms where id=p_room_id for update;
 if not found then raise exception 'room_not_found'; end if;
 if r.host_id<>auth.uid() then raise exception 'host_only'; end if;
 if r.game_key<>'charades' then raise exception 'wrong_game'; end if;
 if r.status<>'waiting' then raise exception 'room_not_waiting'; end if;
 select array_agg(user_id order by joined_at),count(*) into ids,n from public.room_players where room_id=p_room_id;
 if n<2 then raise exception 'need_two_players'; end if;
 select * into c from public.charades_deck where p_difficulty='mixed' or difficulty=p_difficulty order by random() limit 1;
 if c.id is null then raise exception 'charades_deck_empty'; end if;
 first_id:=ids[1];
 delete from public.charades_private_cards where room_id=p_room_id;
 delete from public.charades_scores where room_id=p_room_id;
 insert into public.charades_scores(room_id,team,score) values(p_room_id,1,0),(p_room_id,2,0);
 insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category) values(p_room_id,first_id,c.target_word,c.forbidden_words,c.category);
 insert into public.game_sessions(room_id,game_key,state,current_round,started_at)
 values(p_room_id,'charades',jsonb_build_object('player_order',to_jsonb(ids),'turn_index',0,'current_player_id',first_id,'current_team',1,'turn_seconds',60,'turn_started_at',now(),'turn_ends_at',now()+interval '60 seconds','round_number',1,'turn_count',0,'max_turns',n*2,'phase','playing','correct_count',0,'difficulty',p_difficulty,'used_card_ids',jsonb_build_array(c.id)),1,now())
 on conflict(room_id) do update set game_key='charades',state=excluded.state,current_round=1,started_at=now(),updated_at=now();
 update public.rooms set status='playing' where id=p_room_id;
end; $$;

create or replace function public.charades_card_action(p_room_id uuid,p_action text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.game_sessions%rowtype; c public.charades_deck%rowtype; team_no integer; score_now integer; used_ids bigint[];
begin
 if auth.uid() is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
 if p_action not in ('correct','skip','wrong') then raise exception 'invalid_action'; end if;
 select * into s from public.game_sessions where room_id=p_room_id and game_key='charades' for update;
 if not found then raise exception 'charades_session_not_found'; end if;
 if s.state->>'phase'<>'playing' then raise exception 'game_not_playing'; end if;
 if s.state->>'current_player_id'<>auth.uid()::text then raise exception 'not_your_turn'; end if;
 if now()>(s.state->>'turn_ends_at')::timestamptz then raise exception 'turn_expired'; end if;
 team_no:=(s.state->>'current_team')::integer;
 if p_action='correct' then
   update public.charades_scores set score=score+1 where room_id=p_room_id and team=team_no;
   update public.game_sessions set state=jsonb_set(state,'{correct_count}',to_jsonb(coalesce((state->>'correct_count')::integer,0)+1),true),updated_at=now() where room_id=p_room_id;
 elsif p_action='wrong' then
   update public.charades_scores set score=greatest(score-1,0) where room_id=p_room_id and team=team_no;
 end if;
 used_ids:=array(select jsonb_array_elements_text(coalesce(s.state->'used_card_ids','[]'::jsonb))::bigint);
 select * into c from public.charades_deck d where (s.state->>'difficulty'='mixed' or d.difficulty=s.state->>'difficulty') and not(d.id=any(used_ids)) order by random() limit 1;
 if c.id is null then raise exception 'charades_deck_exhausted'; end if;
 update public.charades_private_cards set target_word=c.target_word,forbidden_words=c.forbidden_words,category=c.category,updated_at=now() where room_id=p_room_id and user_id=auth.uid();
 update public.game_sessions set state=jsonb_set(state,'{used_card_ids}',coalesce(state->'used_card_ids','[]'::jsonb)||to_jsonb(c.id),true),updated_at=now() where room_id=p_room_id;
 select score into score_now from public.charades_scores where room_id=p_room_id and team=team_no;
 return jsonb_build_object('team_score',score_now,'action',p_action);
end; $$;

revoke all on function public.start_charades_game(uuid,text) from public,anon;
grant execute on function public.start_charades_game(uuid,text) to authenticated;
revoke all on function public.charades_card_action(uuid,text) from public,anon;
grant execute on function public.charades_card_action(uuid,text) to authenticated;
