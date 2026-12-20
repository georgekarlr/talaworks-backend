# Sourced by the disposable PostgreSQL 16 runner in its own cloned database.
# The shared helper checks pg_blocking_pids before releasing the first writer.
run_disposable_workflow_admission_concurrency() {
  admin -f tests/sql/workflow-admission-fixture.sql
  disposable_race workflow-start 'select admission_test.start_case();' 'select admission_test.start_case();' success ''
  admin -c 'select admission_test.submit_step(1);'
  disposable_race workflow-accept 'select admission_test.accept_step(1,3);' 'select admission_test.accept_step(1,1);' 42501 'Submission unavailable'
  disposable_race workflow-forward 'select admission_test.decide(1,3);' 'select admission_test.decide(1,3);' success ''
  admin -c 'select admission_test.submit_step(2);'
  admin -c 'select admission_test.accept_step(2,1);'
  disposable_race workflow-decision 'select admission_test.decide(2,1);' 'select admission_test.decide(2,3,true);' 42501 'Transition unavailable'
  admin -f tests/sql/workflow-admission-assertions.sql
}
