do $$begin
 for i in 1..6 loop
  perform admission_test.sharing_race(i,false);
  perform admission_test.sharing_race(i,true);
 end loop;
end $$;
