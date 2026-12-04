create or replace function casino_private.showdown_deal(p_preview boolean,p_contenders integer[]) returns void
language plpgsql set search_path='' as $$
declare
 deck integer[]:=casino_private.shuffle(6);
 q casino_private.showdown_seats;
 v_cards integer[];
 pos integer:=1;
begin
 for q in select * from casino_private.showdown_seats where preview=p_preview order by seat loop
  v_cards:='{}';
  if q.seat=any(p_contenders) then
   v_cards:=deck[pos:pos+1]; pos:=pos+2;
   if q.player_id is null then
    while casino_private.score(v_cards)<16 loop
     v_cards:=array_append(v_cards,deck[pos]); pos:=pos+1;
    end loop;
   end if;
  end if;
  update casino_private.showdown_seats s
  set cards=v_cards,contender=q.seat=any(p_contenders),
   done=(q.player_id is null or casino_private.score(v_cards)>=21),steps=0
  where s.preview=p_preview and s.seat=q.seat;
 end loop;
 update casino_private.showdown_rooms set phase='playing',hand_no=hand_no+1,
  deadline=clock_timestamp()+interval '25 seconds',shoe=deck[pos:],revision=revision+1
 where preview=p_preview;
end $$;
