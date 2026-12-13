// Source-level regression, independent of PostgreSQL and provider access.
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const sql=(name:string)=>readFileSync(new URL('../docs/sql/hosted-d3-workflow-'+name+'-candidate.sql',import.meta.url),'utf8');
test('effective recovery scope holds both actors and group grant during authorization',()=>{
 const source=sql('attachment-retirement');
 const start=source.indexOf('CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_scope_v1');
 const end=source.indexOf('END $scope$;',start);
 assert.ok(start>=0&&end>start);
 const body=source.slice(start,end);
 const order=['storage_lock_budget_v2()','WHERE attempt_id=p_attempt FOR UPDATE','FOR SHARE OF o,m,p','status=\'active\' FOR SHARE','FOR SHARE OF m,p,gg','workflow_staff_step_allowed('].map(s=>body.indexOf(s));
 assert.ok(order.every((v,i)=>v>=0&&(i===0||v>order[i-1])));
 assert.ok(body.includes('auth.uid() IS DISTINCT FROM p_owner AND auth.uid() IS DISTINCT FROM p_operator'));
 assert.ok(body.includes("gg.preset IN ('Owner','Manager')"));
});
test('removal and unspent retirement settle completion hold and reserved quota under locks',()=>{
 const removal=sql('terminal-removal'),unspent=sql('unspent-retirement');
 for(const [source,marker] of [[removal,'CREATE FUNCTION tw_identity.workflow_removal_settle_v1()'],[unspent,'CREATE FUNCTION tw_identity.workflow_retire_unspent_v1(q jsonb)']]){
  const start=source.indexOf(marker),end=source.indexOf('END $f$;',start);
  assert.ok(start>=0&&end>start);
  const body=source.slice(start,end);
  const order=['storage_lock_budget_v2()','organization_database_quota_v1','SELECT remaining_bytes INTO STRICT held','UPDATE tw_identity.database_workflow_transfer_completion_v1 SET remaining_bytes=0','reserved_bytes=reserved_bytes-held','IF NOT FOUND'].map((s,i,a)=>i===5?body.indexOf(s,body.indexOf(a[4])):body.indexOf(s));
  assert.ok(order.every((v,i)=>v>=0&&(i===0||v>order[i-1])));
 }
});
