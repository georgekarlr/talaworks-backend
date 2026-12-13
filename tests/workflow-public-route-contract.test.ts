// Closed source inventory and browser download header regression.
// No provider access, production mount or network request.
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {describeWorkflowCandidate} from '../src/workers/workflow-candidate-inventory.ts';
const id='10000000-0000-4000-8000-000000000001';
const field='/api/v1/organizations/'+id+'/group-directory/'+id+'/workflow-applications/'+id+'/visits/'+id+'/steps/'+id+'/submissions/'+id+'/fields/'+id;
const reservation=field+'/attachment-reservations/'+id;
const multipart=reservation+'/multipart/'+id;
const operator='/api/v1/workflow-attachment-recovery';
const attachments=[
 [field+'/attachment-reservations','reserve','POST'],
 [reservation+'/transfer','transfer','POST'],[reservation+'/receipt','receipt','GET'],
 [field+'/reservation-pages','reservationPage','GET'],[reservation+'/cancel','cancel','POST'],
 [field+'/attachments/'+id+'/detach','detach','POST'],[field+'/attachments','page','GET'],[field+'/attachments/'+id+'/download','download','GET'],
 [reservation+'/multipart','multipartBegin','POST'],[multipart,'multipartStatus','GET'],[multipart+'/parts/1','multipartPart','POST'],
 [multipart+'/finish','multipartFinish','POST'],[multipart+'/commit','multipartCommit','POST']
] as const;
test('13 attachment route templates remain uniquely classified and unavailable',()=>{
 for(const [path,kind,method] of attachments)assert.deepEqual(describeWorkflowCandidate(path),{surface:'attachment',kind,method,available:false});
 assert.equal(describeWorkflowCandidate(multipart+'/parts/3'),undefined);
 assert.equal(describeWorkflowCandidate(field+'/attachments/'+id+'/download/extra'),undefined);
});
test('owner retirement, inspection and cleanup paths remain separate and unavailable',()=>{
 const cases=[
  ['/reservations/page','closedReservationPage','owner'],['/reservations/retire','retireClosed','owner'],['/reservations/retire-unspent','retireUnspent','owner'],
  ['/candidates/page','recoveryCandidates','inspection'],['/jobs/page','recoveryJobs','inspection'],['/approve','recoveryApprove','inspection'],
  ['/jobs/'+id+'/renew','recoveryRenew','inspection'],['/jobs/'+id+'/inspect','recoveryInspect','inspection'],['/jobs/'+id+'/recheck-approve','recoveryRecheckApprove','inspection'],['/jobs/'+id+'/recheck','recoveryRecheck','inspection'],
  ['/jobs/'+id+'/removal-approve','removalApprove','cleanup'],['/jobs/'+id+'/removal-renew','removalRenew','cleanup'],['/jobs/'+id+'/remove','removalExecute','cleanup'],['/jobs/'+id+'/settle','removalSettle','cleanup']
 ] as const;
 for(const [path,kind,surface] of cases)assert.deepEqual(describeWorkflowCandidate(operator+path),{surface,kind,method:'POST',available:false});
});
test('download exposes only fixed receipt headers after successful binary validation and only to configured origin',()=>{
 const source=readFileSync(new URL('../src/workers/workflow-storage-serving-composition.ts',import.meta.url),'utf8');
 const start=source.indexOf("if(route.kind==='download'){"),end=source.indexOf('}else{',start);
 assert.ok(start>=0&&end>start);
 const download=source.slice(start,end);
 assert.ok(download.includes("result.headers.get('content-disposition')!=='attachment'"));
 assert.ok(download.includes("if(origin===frontendOrigin)headers.set('access-control-expose-headers','content-disposition, content-encoding')"));
 assert.equal(source.match(/access-control-expose-headers/g)?.length,1);
});
