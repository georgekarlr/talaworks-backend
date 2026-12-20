-- Single-session replay and stale requests. This does not model lock waits.
do $$
declare p jsonb;
begin
 p:=admission_test.start_case();
 if p is distinct from admission_test.start_case() then raise exception 'Start replay changed';end if;
 perform admission_test.submit_step(1);
 perform admission_test.accept_step(1,3);
 begin perform admission_test.accept_step(1,1);raise exception 'Duplicate acceptance';exception when insufficient_privilege then
  if sqlerrm<>'Submission unavailable' then raise;end if;end;
 p:=admission_test.decide(1,3);
 if p->>'outcome' is distinct from 'next_step' or admission_test.decide(1,3) is distinct from p then raise exception 'Forward replay changed';end if;
 perform admission_test.submit_step(2);
 perform admission_test.accept_step(2,1);
 p:=admission_test.decide(2,1);
 if p->>'outcome' is distinct from 'approve' or admission_test.decide(2,1) is distinct from p then raise exception 'Approval replay changed';end if;
 begin perform admission_test.decide(2,3,true);raise exception 'Conflicting decision';exception when insufficient_privilege then
  if sqlerrm<>'Transition unavailable' then raise;end if;end;
end $$;
