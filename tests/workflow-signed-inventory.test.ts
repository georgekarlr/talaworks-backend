// Source-only inventory drift check; does not execute any migration or RPC.
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {WORKFLOW_SIGNED_FIELDS} from '../src/storage/workflow-attachment-signed-contract.ts';
import {workflowRecoveryRoute} from '../src/workers/workflow-recovery-route.ts';
import {describeWorkflowCandidate,WORKFLOW_CANDIDATE_CAPABILITIES} from '../src/workers/workflow-candidate-inventory.ts';
const finalSql=readFileSync(new URL('../docs/sql/hosted-d3-workflow-conversation-assignment-serving-candidate.sql',import.meta.url),'utf8');
test('final SQL signer allowlist, payload cases and dispatch cases match the TypeScript inventory',()=>{
 const signed=Object.keys(WORKFLOW_SIGNED_FIELDS).sort();
 const allow=finalSql.match(/p_expected_operation=ANY\(ARRAY\[([^\]]+)\]\)/)?.[1];
 assert.ok(allow);
 const authorized=[...allow.matchAll(/'workflow\.(\w+)'/g)].map(m=>m[1]).sort();
 const dispatched=[...finalSql.matchAll(/WHEN 'workflow\.(\w+)' THEN result\s*:=/g)].map(m=>m[1]).sort();
 const payloads=[...finalSql.matchAll(/WHEN 'workflow\.(\w+)' THEN 'p_/g)].map(m=>m[1]).sort();
 assert.deepEqual(authorized,signed);assert.deepEqual(dispatched,signed);assert.deepEqual(payloads,signed);
});
test('recovery candidate remains unavailable and isolated to inspection surface',()=>{
 const path='/api/v1/workflow-attachment-recovery/candidates/page';
 assert.deepEqual(describeWorkflowCandidate(path),{surface:'inspection',kind:'recoveryCandidates',method:'POST',available:false});
 for(const s of ['owner','applicant','staff','cleanup'] as const)assert.equal(workflowRecoveryRoute(path,s),undefined);
 assert.ok(Object.values(WORKFLOW_CANDIDATE_CAPABILITIES).every(v=>v===false));
});
