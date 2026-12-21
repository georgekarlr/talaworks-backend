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
  admin -f tests/sql/workflow-sharing-race-fixture.sql
  local pair
  for pair in 1 2 3 4 5 6; do
    disposable_race "workflow-sharing-$pair" "select admission_test.sharing_race($pair,false);" \
      "select admission_test.sharing_race($pair,true);" success ''
  done
}

# Run in a separate disposable clone. Commit only the fixture preceding
# the ordered calls, so both sessions can see the same frozen file.
run_disposable_workflow_frozen_concurrency() {
  local fixture=tests/sql/workflow-transfer-files-regression.sql
  [[ "$(grep -c '^-- BEGIN ordered cleanup$' "$fixture")" == 1 ]] || return 1
  { sed '/^-- BEGIN ordered cleanup$/,$d' "$fixture"; printf '%s\n' 'commit;'; } | admin
  disposable_race workflow-hold-release "select admission_test.frozen_race('hold');" \
    "select admission_test.frozen_race('blocked');" success ''
  admin -c "select admission_test.frozen_race('resume');"
  admin -c "select admission_test.frozen_race('pin');"
  disposable_race workflow-cleanup-replay "select admission_test.frozen_race('settle');" \
    "select admission_test.frozen_race('settle');" success ''
  admin -c "select admission_test.frozen_race('assert');"
}
