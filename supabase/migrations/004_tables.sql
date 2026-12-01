create table casino_private.rooms(
 id uuid primary key default gen_random_uuid(), name text not null, game text not null check(game in ('blackjack','roulette')),
 status text not null default 'open', phase text not null default 'waiting', config jsonb not null,
 round_no integer not null default 0, deadline timestamptz, turn_id uuid, dealer integer[] not null default '{}',
 shoe integer[] not null default '{}', result text, version bigint not null default 0
);
create table casino_private.seats(
 room_id uuid references casino_private.rooms, player_id uuid references casino_private.players, joined timestamptz default now(),
 wager integer not null default 0, bets jsonb not null default '{}', cards integer[] not null default '{}', action text not null default 'waiting',
 tournament_units bigint, primary key(room_id,player_id)
);
create unique index fc_one_table on casino_private.seats(player_id);
create table casino_private.messages(id bigint generated always as identity primary key,room_id uuid references casino_private.rooms,
 player_id uuid references casino_private.players, body text not null, sent timestamptz not null default now());
create index fc_messages_room on casino_private.messages(room_id,sent);
create table casino_private.actions(id uuid primary key,room_id uuid,player_id uuid,created timestamptz default now());
create table casino_private.results(room_id uuid, round_no integer, player_id uuid, net_units bigint, detail text, ended timestamptz default now(), primary key(room_id,round_no,player_id));
create table casino_private.rankings(room_id uuid,player_id uuid,units bigint,place integer,primary key(room_id,player_id));
alter table casino_private.rooms enable row level security;
alter table casino_private.seats enable row level security;
alter table casino_private.messages enable row level security;
alter table casino_private.actions enable row level security;
alter table casino_private.results enable row level security;
alter table casino_private.rankings enable row level security;
create function casino_private.bounded(n integer) returns integer language plpgsql volatile set search_path='' as $$
declare v bigint;
begin loop
 v:=('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint;
 if v<4294967296-mod(4294967296,n) then return mod(v,n); end if;
end loop;end $$;
create function casino_private.shuffle(decks integer) returns integer[] language plpgsql volatile set search_path='' as $$
declare a integer[]; i integer; j integer; tmp integer;
begin select array_agg(n%52 order by n) into a from generate_series(0,decks*52-1)n;
 for i in reverse cardinality(a)..2 loop j:=1+casino_private.bounded(i);tmp:=a[i];a[i]:=a[j];a[j]:=tmp;end loop;return a;end $$;
create function casino_private.score(cards integer[], low boolean default false) returns integer language sql immutable set search_path='' as $$
 select coalesce(sum(least(10,c%13+1)),0)::int+case when not low and bool_or(c%13=0) and sum(least(10,c%13+1))<=11 then 10 else 0 end from unnest(cards)c $$;
create table casino_private.roulette_bets(american boolean, label text, pockets text[], gross integer, primary key(american,label));
alter table casino_private.roulette_bets enable row level security;
create function casino_private.member() returns uuid language plpgsql security definer set search_path='' as $$
begin if not exists(select from casino_private.players where id=auth.uid() and active) then raise exception 'Active invitation required';end if;return auth.uid();end $$;
create function public.fc_room_create(title text, game text, options jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.require_admin(); rid uuid; cfg jsonb;
begin
 cfg:='{"min":1,"max":100,"capacity":15,"seconds":30,"rounds":0,"start":1000,"decks":6,"american":false,"soft17":false,"visible":true}'::jsonb||options;
 if length(trim(title)) not between 1 and 60 or (cfg->>'min')::int not between 1 and 100000 or (cfg->>'max')::int not between (cfg->>'min')::int and 100000 or (cfg->>'capacity')::int not between 1 and 15 or (cfg->>'seconds')::int not between 10 and 180 or (cfg->>'decks')::int not between 1 and 8 or (cfg->>'start')::int not between 1 and 1000000 or (cfg->>'rounds')::int not between 0 and 200 then raise exception 'Invalid settings';end if;
 if game='blackjack' and (cfg->>'decks')::int*52<((cfg->>'capacity')::int+1)*10 then raise exception 'Increase decks or reduce seats';end if;
 insert into casino_private.rooms(name,game,config) values(trim(title),game,cfg) returning id into rid;return rid;end $$;
insert into casino_private.rooms(name,game,config) select title,g,'{"min":1,"max":100,"capacity":15,"seconds":30,"rounds":0,"start":1000,"decks":6,"american":false,"soft17":false,"visible":true}' from (values('The Emerald Room','blackjack'),('Monte Carlo','roulette')) x(title,g);
create function casino_private.credit(rid uuid,uid uuid,delta bigint) returns void language plpgsql set search_path='' as $$
begin
 if exists(select from casino_private.seats where room_id=rid and player_id=uid and tournament_units is not null) then
 update casino_private.seats set tournament_units=tournament_units+delta where room_id=rid and player_id=uid and tournament_units+delta>=0;
 else update casino_private.players set balance_half_chips=balance_half_chips+delta where id=uid and balance_half_chips+delta>=0;
 end if;if not found then raise exception 'Insufficient chips';end if;end $$;
create function casino_private.draw(rid uuid) returns integer language plpgsql set search_path='' as $$
declare v integer;
begin select shoe[1] into v from casino_private.rooms where id=rid;
 if v is null then raise exception 'Shoe exhausted';end if;
 update casino_private.rooms set shoe=shoe[2:] where id=rid;return v;end $$;
insert into casino_private.roulette_bets values (false,'straight-0',array['0'],36),
(false,'straight-1',array['1'],36),
(false,'straight-2',array['2'],36),
(false,'straight-3',array['3'],36),
(false,'straight-4',array['4'],36),
(false,'straight-5',array['5'],36),
(false,'straight-6',array['6'],36),
(false,'straight-7',array['7'],36),
(false,'straight-8',array['8'],36),
(false,'straight-9',array['9'],36),
(false,'straight-10',array['10'],36),
(false,'straight-11',array['11'],36),
(false,'straight-12',array['12'],36),
(false,'straight-13',array['13'],36),
(false,'straight-14',array['14'],36),
(false,'straight-15',array['15'],36),
(false,'straight-16',array['16'],36),
(false,'straight-17',array['17'],36),
(false,'straight-18',array['18'],36),
(false,'straight-19',array['19'],36),
(false,'straight-20',array['20'],36),
(false,'straight-21',array['21'],36),
(false,'straight-22',array['22'],36),
(false,'straight-23',array['23'],36),
(false,'straight-24',array['24'],36),
(false,'straight-25',array['25'],36),
(false,'straight-26',array['26'],36),
(false,'straight-27',array['27'],36),
(false,'straight-28',array['28'],36),
(false,'straight-29',array['29'],36),
(false,'straight-30',array['30'],36),
(false,'straight-31',array['31'],36),
(false,'straight-32',array['32'],36),
(false,'straight-33',array['33'],36),
(false,'straight-34',array['34'],36),
(false,'straight-35',array['35'],36),
(false,'straight-36',array['36'],36),
(false,'red',array['1','3','5','7','9','12','14','16','18','19','21','23','25','27','30','32','34','36'],2),
(false,'black',array['2','4','6','8','10','11','13','15','17','20','22','24','26','28','29','31','33','35'],2),
(false,'even',array['2','4','6','8','10','12','14','16','18','20','22','24','26','28','30','32','34','36'],2),
(false,'odd',array['1','3','5','7','9','11','13','15','17','19','21','23','25','27','29','31','33','35'],2),
(false,'low',array['1','2','3','4','5','6','7','8','9','10','11','12','13','14','15','16','17','18'],2),
(false,'high',array['19','20','21','22','23','24','25','26','27','28','29','30','31','32','33','34','35','36'],2),
(false,'dozen-1',array['1','2','3','4','5','6','7','8','9','10','11','12'],3),
(false,'column-1',array['1','4','7','10','13','16','19','22','25','28','31','34'],3),
(false,'dozen-2',array['13','14','15','16','17','18','19','20','21','22','23','24'],3),
(false,'column-2',array['2','5','8','11','14','17','20','23','26','29','32','35'],3),
(false,'dozen-3',array['25','26','27','28','29','30','31','32','33','34','35','36'],3),
(false,'column-3',array['3','6','9','12','15','18','21','24','27','30','33','36'],3),
(false,'split-1-2',array['1','2'],18),
(false,'split-1-4',array['1','4'],18),
(false,'corner-1',array['1','2','4','5'],9),
(false,'street-1',array['1','2','3'],12),
(false,'line-1',array['1','2','3','4','5','6'],6),
(false,'split-2-3',array['2','3'],18),
(false,'split-2-5',array['2','5'],18),
(false,'corner-2',array['2','3','5','6'],9),
(false,'split-3-6',array['3','6'],18),
(false,'split-4-5',array['4','5'],18),
(false,'split-4-7',array['4','7'],18),
(false,'corner-4',array['4','5','7','8'],9),
(false,'street-4',array['4','5','6'],12),
(false,'line-4',array['4','5','6','7','8','9'],6),
(false,'split-5-6',array['5','6'],18),
(false,'split-5-8',array['5','8'],18),
(false,'corner-5',array['5','6','8','9'],9),
(false,'split-6-9',array['6','9'],18),
(false,'split-7-8',array['7','8'],18),
(false,'split-7-10',array['7','10'],18),
(false,'corner-7',array['7','8','10','11'],9),
(false,'street-7',array['7','8','9'],12),
(false,'line-7',array['7','8','9','10','11','12'],6),
(false,'split-8-9',array['8','9'],18),
(false,'split-8-11',array['8','11'],18),
(false,'corner-8',array['8','9','11','12'],9),
(false,'split-9-12',array['9','12'],18),
(false,'split-10-11',array['10','11'],18),
(false,'split-10-13',array['10','13'],18),
(false,'corner-10',array['10','11','13','14'],9),
(false,'street-10',array['10','11','12'],12),
(false,'line-10',array['10','11','12','13','14','15'],6),
(false,'split-11-12',array['11','12'],18),
(false,'split-11-14',array['11','14'],18),
(false,'corner-11',array['11','12','14','15'],9),
(false,'split-12-15',array['12','15'],18),
(false,'split-13-14',array['13','14'],18),
(false,'split-13-16',array['13','16'],18),
(false,'corner-13',array['13','14','16','17'],9),
(false,'street-13',array['13','14','15'],12),
(false,'line-13',array['13','14','15','16','17','18'],6),
(false,'split-14-15',array['14','15'],18),
(false,'split-14-17',array['14','17'],18),
(false,'corner-14',array['14','15','17','18'],9),
(false,'split-15-18',array['15','18'],18),
(false,'split-16-17',array['16','17'],18),
(false,'split-16-19',array['16','19'],18),
(false,'corner-16',array['16','17','19','20'],9),
(false,'street-16',array['16','17','18'],12),
(false,'line-16',array['16','17','18','19','20','21'],6),
(false,'split-17-18',array['17','18'],18),
(false,'split-17-20',array['17','20'],18),
(false,'corner-17',array['17','18','20','21'],9),
(false,'split-18-21',array['18','21'],18),
(false,'split-19-20',array['19','20'],18),
(false,'split-19-22',array['19','22'],18),
(false,'corner-19',array['19','20','22','23'],9),
(false,'street-19',array['19','20','21'],12),
(false,'line-19',array['19','20','21','22','23','24'],6),
(false,'split-20-21',array['20','21'],18),
(false,'split-20-23',array['20','23'],18),
(false,'corner-20',array['20','21','23','24'],9),
(false,'split-21-24',array['21','24'],18),
(false,'split-22-23',array['22','23'],18),
(false,'split-22-25',array['22','25'],18),
(false,'corner-22',array['22','23','25','26'],9),
(false,'street-22',array['22','23','24'],12),
(false,'line-22',array['22','23','24','25','26','27'],6),
(false,'split-23-24',array['23','24'],18),
(false,'split-23-26',array['23','26'],18),
(false,'corner-23',array['23','24','26','27'],9),
(false,'split-24-27',array['24','27'],18),
(false,'split-25-26',array['25','26'],18),
(false,'split-25-28',array['25','28'],18),
(false,'corner-25',array['25','26','28','29'],9),
(false,'street-25',array['25','26','27'],12),
(false,'line-25',array['25','26','27','28','29','30'],6),
(false,'split-26-27',array['26','27'],18),
(false,'split-26-29',array['26','29'],18),
(false,'corner-26',array['26','27','29','30'],9),
(false,'split-27-30',array['27','30'],18),
(false,'split-28-29',array['28','29'],18),
(false,'split-28-31',array['28','31'],18),
(false,'corner-28',array['28','29','31','32'],9),
(false,'street-28',array['28','29','30'],12),
(false,'line-28',array['28','29','30','31','32','33'],6),
(false,'split-29-30',array['29','30'],18),
(false,'split-29-32',array['29','32'],18),
(false,'corner-29',array['29','30','32','33'],9),
(false,'split-30-33',array['30','33'],18),
(false,'split-31-32',array['31','32'],18),
(false,'split-31-34',array['31','34'],18),
(false,'corner-31',array['31','32','34','35'],9),
(false,'street-31',array['31','32','33'],12),
(false,'line-31',array['31','32','33','34','35','36'],6),
(false,'split-32-33',array['32','33'],18),
(false,'split-32-35',array['32','35'],18),
(false,'corner-32',array['32','33','35','36'],9),
(false,'split-33-36',array['33','36'],18),
(false,'split-34-35',array['34','35'],18),
(false,'street-34',array['34','35','36'],12),
(false,'split-35-36',array['35','36'],18),
(false,'split-0-1',array['0','1'],18),
(false,'split-0-2',array['0','2'],18),
(false,'split-0-3',array['0','3'],18),
(false,'trio-012',array['0','1','2'],12),
(false,'trio-023',array['0','2','3'],12),
(false,'first-four',array['0','1','2','3'],9),
(true,'straight-0',array['0'],36),
(true,'straight-1',array['1'],36),
(true,'straight-2',array['2'],36),
(true,'straight-3',array['3'],36),
(true,'straight-4',array['4'],36),
(true,'straight-5',array['5'],36),
(true,'straight-6',array['6'],36),
(true,'straight-7',array['7'],36),
(true,'straight-8',array['8'],36),
(true,'straight-9',array['9'],36),
(true,'straight-10',array['10'],36),
(true,'straight-11',array['11'],36),
(true,'straight-12',array['12'],36),
(true,'straight-13',array['13'],36),
(true,'straight-14',array['14'],36),
(true,'straight-15',array['15'],36),
(true,'straight-16',array['16'],36),
(true,'straight-17',array['17'],36),
(true,'straight-18',array['18'],36),
(true,'straight-19',array['19'],36),
(true,'straight-20',array['20'],36),
(true,'straight-21',array['21'],36),
(true,'straight-22',array['22'],36),
(true,'straight-23',array['23'],36),
(true,'straight-24',array['24'],36),
(true,'straight-25',array['25'],36),
(true,'straight-26',array['26'],36),
(true,'straight-27',array['27'],36),
(true,'straight-28',array['28'],36),
(true,'straight-29',array['29'],36),
(true,'straight-30',array['30'],36),
(true,'straight-31',array['31'],36),
(true,'straight-32',array['32'],36),
(true,'straight-33',array['33'],36),
(true,'straight-34',array['34'],36),
(true,'straight-35',array['35'],36),
(true,'straight-36',array['36'],36),
(true,'straight-00',array['00'],36),
(true,'red',array['1','3','5','7','9','12','14','16','18','19','21','23','25','27','30','32','34','36'],2),
(true,'black',array['2','4','6','8','10','11','13','15','17','20','22','24','26','28','29','31','33','35'],2),
(true,'even',array['2','4','6','8','10','12','14','16','18','20','22','24','26','28','30','32','34','36'],2),
(true,'odd',array['1','3','5','7','9','11','13','15','17','19','21','23','25','27','29','31','33','35'],2),
(true,'low',array['1','2','3','4','5','6','7','8','9','10','11','12','13','14','15','16','17','18'],2),
(true,'high',array['19','20','21','22','23','24','25','26','27','28','29','30','31','32','33','34','35','36'],2),
(true,'dozen-1',array['1','2','3','4','5','6','7','8','9','10','11','12'],3),
(true,'column-1',array['1','4','7','10','13','16','19','22','25','28','31','34'],3),
(true,'dozen-2',array['13','14','15','16','17','18','19','20','21','22','23','24'],3),
(true,'column-2',array['2','5','8','11','14','17','20','23','26','29','32','35'],3),
(true,'dozen-3',array['25','26','27','28','29','30','31','32','33','34','35','36'],3),
(true,'column-3',array['3','6','9','12','15','18','21','24','27','30','33','36'],3),
(true,'split-1-2',array['1','2'],18),
(true,'split-1-4',array['1','4'],18),
(true,'corner-1',array['1','2','4','5'],9),
(true,'street-1',array['1','2','3'],12),
(true,'line-1',array['1','2','3','4','5','6'],6),
(true,'split-2-3',array['2','3'],18),
(true,'split-2-5',array['2','5'],18),
(true,'corner-2',array['2','3','5','6'],9),
(true,'split-3-6',array['3','6'],18),
(true,'split-4-5',array['4','5'],18),
(true,'split-4-7',array['4','7'],18),
(true,'corner-4',array['4','5','7','8'],9),
(true,'street-4',array['4','5','6'],12),
(true,'line-4',array['4','5','6','7','8','9'],6),
(true,'split-5-6',array['5','6'],18),
(true,'split-5-8',array['5','8'],18),
(true,'corner-5',array['5','6','8','9'],9),
(true,'split-6-9',array['6','9'],18),
(true,'split-7-8',array['7','8'],18),
(true,'split-7-10',array['7','10'],18),
(true,'corner-7',array['7','8','10','11'],9),
(true,'street-7',array['7','8','9'],12),
(true,'line-7',array['7','8','9','10','11','12'],6),
(true,'split-8-9',array['8','9'],18),
(true,'split-8-11',array['8','11'],18),
(true,'corner-8',array['8','9','11','12'],9),
(true,'split-9-12',array['9','12'],18),
(true,'split-10-11',array['10','11'],18),
(true,'split-10-13',array['10','13'],18),
(true,'corner-10',array['10','11','13','14'],9),
(true,'street-10',array['10','11','12'],12),
(true,'line-10',array['10','11','12','13','14','15'],6),
(true,'split-11-12',array['11','12'],18),
(true,'split-11-14',array['11','14'],18),
(true,'corner-11',array['11','12','14','15'],9),
(true,'split-12-15',array['12','15'],18),
(true,'split-13-14',array['13','14'],18),
(true,'split-13-16',array['13','16'],18),
(true,'corner-13',array['13','14','16','17'],9),
(true,'street-13',array['13','14','15'],12),
(true,'line-13',array['13','14','15','16','17','18'],6),
(true,'split-14-15',array['14','15'],18),
(true,'split-14-17',array['14','17'],18),
(true,'corner-14',array['14','15','17','18'],9),
(true,'split-15-18',array['15','18'],18),
(true,'split-16-17',array['16','17'],18),
(true,'split-16-19',array['16','19'],18),
(true,'corner-16',array['16','17','19','20'],9),
(true,'street-16',array['16','17','18'],12),
(true,'line-16',array['16','17','18','19','20','21'],6),
(true,'split-17-18',array['17','18'],18),
(true,'split-17-20',array['17','20'],18),
(true,'corner-17',array['17','18','20','21'],9),
(true,'split-18-21',array['18','21'],18),
(true,'split-19-20',array['19','20'],18),
(true,'split-19-22',array['19','22'],18),
(true,'corner-19',array['19','20','22','23'],9),
(true,'street-19',array['19','20','21'],12),
(true,'line-19',array['19','20','21','22','23','24'],6),
(true,'split-20-21',array['20','21'],18),
(true,'split-20-23',array['20','23'],18),
(true,'corner-20',array['20','21','23','24'],9),
(true,'split-21-24',array['21','24'],18),
(true,'split-22-23',array['22','23'],18),
(true,'split-22-25',array['22','25'],18),
(true,'corner-22',array['22','23','25','26'],9),
(true,'street-22',array['22','23','24'],12),
(true,'line-22',array['22','23','24','25','26','27'],6),
(true,'split-23-24',array['23','24'],18),
(true,'split-23-26',array['23','26'],18),
(true,'corner-23',array['23','24','26','27'],9),
(true,'split-24-27',array['24','27'],18),
(true,'split-25-26',array['25','26'],18),
(true,'split-25-28',array['25','28'],18),
(true,'corner-25',array['25','26','28','29'],9),
(true,'street-25',array['25','26','27'],12),
(true,'line-25',array['25','26','27','28','29','30'],6),
(true,'split-26-27',array['26','27'],18),
(true,'split-26-29',array['26','29'],18),
(true,'corner-26',array['26','27','29','30'],9),
(true,'split-27-30',array['27','30'],18),
(true,'split-28-29',array['28','29'],18),
(true,'split-28-31',array['28','31'],18),
(true,'corner-28',array['28','29','31','32'],9),
(true,'street-28',array['28','29','30'],12),
(true,'line-28',array['28','29','30','31','32','33'],6),
(true,'split-29-30',array['29','30'],18),
(true,'split-29-32',array['29','32'],18),
(true,'corner-29',array['29','30','32','33'],9),
(true,'split-30-33',array['30','33'],18),
(true,'split-31-32',array['31','32'],18),
(true,'split-31-34',array['31','34'],18),
(true,'corner-31',array['31','32','34','35'],9),
(true,'street-31',array['31','32','33'],12),
(true,'line-31',array['31','32','33','34','35','36'],6),
(true,'split-32-33',array['32','33'],18),
(true,'split-32-35',array['32','35'],18),
(true,'corner-32',array['32','33','35','36'],9),
(true,'split-33-36',array['33','36'],18),
(true,'split-34-35',array['34','35'],18),
(true,'street-34',array['34','35','36'],12),
(true,'split-35-36',array['35','36'],18),
(true,'basket',array['0','00','1','2','3'],7);
alter table casino_private.seats add column hands jsonb not null default '[]', add column insurance integer not null default 0;
create function casino_private.advance(rid uuid) returns void language plpgsql set search_path='' as $$
declare r casino_private.rooms; s casino_private.seats; next_player uuid; pocket text; d int; p int; gross bigint; stake bigint; h jsonb; totalbet bigint; net bigint; is_natural boolean;
begin
 select * into strict r from casino_private.rooms where id=rid for update;
 if r.status<>'open' then return;end if;
 if r.phase='betting' and clock_timestamp()>=r.deadline then
 if not exists(select from casino_private.seats where room_id=rid and wager>0) then
 update casino_private.rooms set phase='waiting',deadline=null where id=rid;return;end if;
 if r.game='blackjack' then
 if cardinality(r.shoe)<greatest(78,((r.config->>'capacity')::int+1)*16) then update casino_private.rooms set shoe=casino_private.shuffle((r.config->>'decks')::int) where id=rid;end if;
 for s in select * from casino_private.seats where room_id=rid and wager>0 order by joined,player_id loop
 update casino_private.seats set cards=array[casino_private.draw(rid),casino_private.draw(rid)],action='playing' where room_id=rid and player_id=s.player_id;end loop;
 r.dealer:=array[casino_private.draw(rid),casino_private.draw(rid)];
 update casino_private.rooms set dealer=r.dealer,phase='playing',turn_id=null where id=rid;
 if casino_private.score(r.dealer)=21 then update casino_private.seats set action='stand' where room_id=rid and wager>0;
 else update casino_private.seats set action='stand' where room_id=rid and casino_private.score(cards)=21;end if;
 else
 p:=casino_private.bounded(case when (r.config->>'american')::bool then 38 else 37 end);
 pocket:=case when p=37 then '00' else p::text end;
 end if;
 elsif r.phase='playing' then
 if r.turn_id is not null and clock_timestamp()>=r.deadline then update casino_private.seats set action='stand' where room_id=rid and player_id=r.turn_id and action='playing';end if;
 else return;end if;
 if r.game='blackjack' then
 for s in select * from casino_private.seats where room_id=rid and wager>0 order by joined,player_id loop
 if s.action<>'playing' and jsonb_array_length(s.hands)=1 and s.hands->0 ? 'pending' then
 update casino_private.seats set hands=jsonb_build_array(jsonb_build_object('score',casino_private.score(s.cards),'stake',s.wager)),cards=array[(s.hands->0->>'pending')::int,casino_private.draw(rid)],wager=(s.hands->0->>'stake')::int,action=case when (s.hands->0->>'pending')::int%13=0 then 'stand' else 'playing' end where room_id=rid and player_id=s.player_id;
 end if;end loop;
 select player_id into next_player from casino_private.seats where room_id=rid and action='playing' order by joined,player_id limit 1;
 if next_player is not null then
 if r.turn_id is distinct from next_player or r.phase='betting' then update casino_private.rooms set turn_id=next_player,deadline=clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int) where id=rid;end if;return;end if;
 while casino_private.score(r.dealer)<17 or ((r.config->>'soft17')::bool and casino_private.score(r.dealer)=17 and casino_private.score(r.dealer,true)=7) loop r.dealer:=array_append(r.dealer,casino_private.draw(rid));end loop;
 d:=casino_private.score(r.dealer);
 end if;
 for s in select * from casino_private.seats where room_id=rid and wager>0 loop
 totalbet:=s.wager*2;gross:=0;
 if r.game='roulette' then
 select coalesce(sum((b.value)::int*2*w.gross),0) into gross from jsonb_each_text(s.bets)b join casino_private.roulette_bets w on w.label=b.key and w.american=(r.config->>'american')::bool where pocket=any(w.pockets);
 else
 is_natural:=s.hands='[]' and cardinality(s.cards)=2 and casino_private.score(s.cards)=21;
 for h in select value from jsonb_array_elements(s.hands||jsonb_build_array(jsonb_build_object('score',casino_private.score(s.cards),'stake',s.wager))) loop
 p:=(h->>'score')::int;stake:=(h->>'stake')::int*2;
 gross:=gross+case when s.action='surrender' then stake/2 when d=21 and cardinality(r.dealer)=2 then case when is_natural then stake else 0 end when is_natural then stake*5/2 when p>21 then 0 when d>21 or p>d then stake*2 when p=d then stake else 0 end;
 end loop;
 if jsonb_array_length(s.hands)>0 then totalbet:=totalbet+(s.hands->0->>'stake')::int*2;end if;
 end if;
 perform casino_private.credit(rid,s.player_id,gross);net:=gross-totalbet;
 insert into casino_private.results values(rid,r.round_no,s.player_id,net,coalesce(pocket,'Dealer '||d),now());
 update casino_private.seats set action=case when net>0 then 'won' when net=0 then 'push' else 'lost' end where room_id=rid and player_id=s.player_id;
 end loop;
 update casino_private.rooms set phase='settled',round_no=r.round_no,dealer=r.dealer,result=coalesce(pocket,'Dealer '||d),turn_id=null,deadline=null where id=rid;
 if (r.config->>'rounds')::int>0 and r.round_no>=(r.config->>'rounds')::int then
 insert into casino_private.rankings select rid,player_id,tournament_units,dense_rank() over(order by tournament_units desc) from casino_private.seats where room_id=rid;
 update casino_private.rooms set status='finished' where id=rid;end if;
end $$;

create function public.fc_act(rid uuid, command text, payload jsonb, request_id uuid, expected_round int)
returns void language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member();r casino_private.rooms;s casino_private.seats;qty int; entry record;admin_ok boolean;
begin
 select * into strict r from casino_private.rooms where id=rid for update;
 select admin into admin_ok from casino_private.players where id=uid;
 if exists(select from casino_private.actions a where a.id=request_id and a.player_id=uid and a.room_id=rid) then return;end if;
 insert into casino_private.actions values(request_id,rid,uid,now());
 select * into s from casino_private.seats where room_id=rid and player_id=uid;
 if command='join' then
 if s.player_id is not null then return;end if;
 if r.status<>'open' or ((r.config->>'rounds')::int>0 and r.round_no>0) or (select count(*) from casino_private.seats where room_id=rid)>=(r.config->>'capacity')::int then raise exception 'Table unavailable';end if;
 insert into casino_private.seats(room_id,player_id,tournament_units) values(rid,uid,case when (r.config->>'rounds')::int>0 then (r.config->>'start')::int*2 end);return;
 end if;
 if s.player_id is null and not admin_ok then raise exception 'Join the table first';end if;
 if command='leave' then
 if r.phase in ('playing','betting') and s.wager>0 or (r.config->>'rounds')::int>0 and r.round_no>0 and r.status<>'finished' then raise exception 'Finish the game first';end if;
 delete from casino_private.seats where room_id=rid and player_id=uid;return;end if;
 if command='chat' then
 if s.player_id is null or coalesce(length(trim(payload->>'body')),0) not between 1 and 500 then raise exception 'Invalid message';end if;
 insert into casino_private.messages(room_id,player_id,body) values(rid,uid,trim(payload->>'body'));return;end if;
 if r.status<>'open' or expected_round is distinct from r.round_no then raise exception 'Refresh table';end if;
 if command='tick' then perform casino_private.advance(rid);return;end if;
 if command='start' then
 if r.phase not in ('settled','waiting') then raise exception 'Round already active';end if;
 if (r.config->>'rounds')::int>0 and not admin_ok then raise exception 'Host starts tournament rounds';end if;
 update casino_private.seats set cards='{}',bets='{}',wager=0,action='waiting',hands='[]' where room_id=rid;
 update casino_private.rooms set phase='betting',round_no=round_no+1,dealer='{}',result=null,deadline=clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int) where id=rid;return;end if;
 if s.player_id is null or clock_timestamp()>=r.deadline then raise exception 'Action window closed';end if;
 if command='bet' and r.phase='betting' then
 if s.wager>0 then raise exception 'Wager already locked';end if;
 if r.game='roulette' then
 qty:=0;
 for entry in select * from jsonb_each_text(payload->'bets') loop
 if entry.value::int<=0 or not exists(select from casino_private.roulette_bets where label=entry.key and american=(r.config->>'american')::bool) then raise exception 'Invalid roulette bet';end if;
 qty:=qty+entry.value::int;end loop;
 else qty:=(payload->>'amount')::int;end if;
 if qty is null or qty not between (r.config->>'min')::int and (r.config->>'max')::int then raise exception 'Wager outside table limits';end if;
 perform casino_private.credit(rid,uid,-2*qty);
 update casino_private.seats set wager=qty,bets=coalesce(payload->'bets','{}'),action='ready' where room_id=rid and player_id=uid;return;end if;
 if r.phase<>'playing' or r.turn_id is distinct from uid or s.action<>'playing' or r.game<>'blackjack' then raise exception 'Wait for your turn';end if;
 case command
 when 'stand' then update casino_private.seats set action='stand' where room_id=rid and player_id=uid;
 when 'hit','double' then
 if command='double' then if cardinality(s.cards)<>2 then raise exception 'Double on first two cards';end if;perform casino_private.credit(rid,uid,-2*s.wager);s.wager:=s.wager*2;end if;
 s.cards:=array_append(s.cards,casino_private.draw(rid));
 update casino_private.seats set cards=s.cards,wager=s.wager,action=case when command='double' or casino_private.score(s.cards)>=21 then 'stand' else 'playing' end where room_id=rid and player_id=uid;
 when 'split' then
 if cardinality(s.cards)<>2 or s.hands<>'[]' or s.cards[1]%13<>s.cards[2]%13 then raise exception 'Split requires a matching pair';end if;
 perform casino_private.credit(rid,uid,-2*s.wager);
 update casino_private.seats set hands=jsonb_build_array(jsonb_build_object('pending',s.cards[2],'stake',s.wager)),cards=array[s.cards[1],casino_private.draw(rid)],action=case when s.cards[1]%13=0 then 'stand' else 'playing' end where room_id=rid and player_id=uid;
 when 'surrender' then
 if not coalesce((r.config->>'surrender')::bool,false) or cardinality(s.cards)<>2 or s.hands<>'[]' then raise exception 'Surrender unavailable';end if;
 update casino_private.seats set action='surrender' where room_id=rid and player_id=uid;
 else raise exception 'Unknown action';end case;
 update casino_private.rooms set deadline=clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int) where id=rid;
 perform casino_private.advance(rid);
end $$;
create function public.fc_view(rid uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=auth.uid();me casino_private.players;r casino_private.rooms;output jsonb;
begin
 select * into me from casino_private.players where id=uid and active;
 if not found then return jsonb_build_object('member',false);end if;
 select jsonb_build_object('member',true,'id',uid,'name',me.display_name,'chips',me.balance_half_chips/2.0,'admin',me.admin,
 'seat',(select room_id from casino_private.seats where player_id=uid),
 'tables',(select coalesce(jsonb_agg(to_jsonb(t) order by name),'[]') from (select g.id,g.name,g.game,g.status,g.phase,g.round_no,g.config,count(s.player_id) as seated from casino_private.rooms g left join casino_private.seats s on s.room_id=g.id group by g.id)t),
 'history',(select coalesce(jsonb_agg(to_jsonb(h)),'[]') from (select g.name,x.round_no,x.net_units/2.0 as net,x.detail,x.ended from casino_private.results x join casino_private.rooms g on g.id=x.room_id where x.player_id=uid order by ended desc limit 30)h),
 'leaders',(select coalesce(jsonb_agg(to_jsonb(l)),'[]') from (select p.display_name,count(*) wins from casino_private.rankings k join casino_private.players p on p.id=k.player_id where k.place=1 group by p.id order by wins desc limit 20)l)) into output;
 if rid is null then return output;end if;
 if not me.admin and not exists(select from casino_private.seats where room_id=rid and player_id=uid) then raise exception 'Join table first';end if;
 select * into strict r from casino_private.rooms where id=rid;
 return output||jsonb_build_object('room',jsonb_build_object('id',rid,'name',r.name,'game',r.game,'phase',r.phase,'status',r.status,'round',r.round_no,'config',r.config,'turn',r.turn_id,'deadline',r.deadline,'result',r.result,
 'dealer',case when r.phase='playing' then r.dealer[1:1] else r.dealer end,
 'seats',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.display_name,'chips',coalesce(s.tournament_units,p.balance_half_chips)/2.0,'wager',s.wager,'action',s.action,'cards',case when p.id=uid or (r.config->>'visible')::bool or r.phase='settled' then s.cards else '{}'::int[] end) order by s.joined),'[]') from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=rid),
 'chat',(select coalesce(jsonb_agg(to_jsonb(m) order by m.sent),'[]') from (select m.id,p.display_name,m.body,m.sent from casino_private.messages m join casino_private.players p on p.id=m.player_id where m.room_id=rid and m.sent>clock_timestamp()-interval '1 hour' order by m.sent desc limit 50)m)));
end $$;
revoke all on all functions in schema casino_private from public,anon,authenticated;
revoke all on function public.fc_view(uuid),public.fc_act(uuid,text,jsonb,uuid,int),public.fc_room_create(text,text,jsonb) from public,anon;
grant execute on function public.fc_view(uuid),public.fc_act(uuid,text,jsonb,uuid,int),public.fc_room_create(text,text,jsonb) to authenticated;
