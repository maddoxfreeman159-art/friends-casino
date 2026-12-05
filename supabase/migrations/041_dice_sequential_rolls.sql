create or replace function casino_private.dice_roll() returns void
language plpgsql set search_path='' as $$
declare started timestamptz:=clock_timestamp(); rollers integer;
begin
 update casino_private.dice_seats
 set die_one=1+casino_private.bounded(6),die_two=1+casino_private.bounded(6)
 where competing;
 get diagnostics rollers=row_count;
 update casino_private.dice_room set phase='rolling',round_no=round_no+1,began_at=started,
  ends_at=started+greatest(1,rollers)*interval '3.5 seconds',revision=revision+1 where singleton;
end $$;
