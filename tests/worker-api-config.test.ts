import test from 'node:test';
import assert from 'node:assert/strict';
import {readWorkerApiConfig} from '../src/workers/api-config.ts';
const fixture={TALAWORKS_WORKER_API_REVIEWED:'true',SUPABASE_URL:'https://example.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',FRONTEND_ORIGIN:'https://app.example.test',TALAWORKS_AUTH_PRIVATE_KEY_PEM:'synthetic-not-a-real-key',TALAWORKS_AUTH_KEY_ID:'test',TALAWORKS_AUTH_CHALLENGE_SECRET:'a'.repeat(64)};
test('explicit review and complete bindings required',()=>{
 assert.equal(readWorkerApiConfig({}),undefined);
 assert.equal(readWorkerApiConfig({...fixture,TALAWORKS_WORKER_API_REVIEWED:'false'}),undefined);
 for(const k of Object.keys(fixture))assert.equal(readWorkerApiConfig({...fixture,[k]:undefined}),undefined);
 assert.ok(readWorkerApiConfig(fixture));
});
test('rejects privileged key, wrong provider/origin and unsafe URLs',()=>{
 for(const patch of [{SUPABASE_PUBLISHABLE_KEY:'sb_secret_test'},{SUPABASE_URL:'https://example.supabase.co.evil.test'},{SUPABASE_URL:'https://example.supabase.co/path'},{FRONTEND_ORIGIN:'http://app.example.test'},{FRONTEND_ORIGIN:'https://app.example.test?x=1'},{FRONTEND_ORIGIN:'https://user@app.example.test'}])assert.equal(readWorkerApiConfig({...fixture,...patch}),undefined);
});
test('all optional feature flags remain off for first API-only release',()=>{
 for(const flag of ['TALAWORKS_ATTACHMENT_TRANSFER_ENABLED','TALAWORKS_REGISTRATION_ENABLED','TALAWORKS_SESSION_RENEWAL_ENABLED','TALAWORKS_GROUP_DIRECTORY_ENABLED','TALAWORKS_FUTURE_ENABLED']){
 assert.equal(readWorkerApiConfig({...fixture,[flag]:'true'}),undefined);
 assert.ok(readWorkerApiConfig({...fixture,[flag]:'false'}));
 }
});

test('credential metadata matches the existing credential service contract',()=>{
 for(const patch of [{TALAWORKS_AUTH_KEY_ID:'bad key'},{TALAWORKS_AUTH_KEY_ID:'a'.repeat(81)},{TALAWORKS_AUTH_CHALLENGE_SECRET:'a'.repeat(32)},{TALAWORKS_AUTH_CHALLENGE_SECRET:'z'.repeat(64)}])assert.equal(readWorkerApiConfig({...fixture,...patch}),undefined);
});

test('organization discovery matches the independent Worker review gate',()=>{
 for(const value of [undefined,false,'false','TRUE',''])assert.equal(readWorkerApiConfig({...fixture,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:value})?.organizationRoutesReviewed,false);
 assert.equal(readWorkerApiConfig({...fixture,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true'})?.organizationRoutesReviewed,true);
});

test('C3 runtime flags require reviewed organization, directory and intake in order',()=>{
 const group={TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig({...fixture,...group})?.groupDirectoryEnabled,false);
 assert.equal(readWorkerApiConfig({...fixture,...group})?.groupIntakeSettingsEnabled,false);
 const dir={...fixture,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig(dir)?.groupDirectoryEnabled,true);
 assert.equal(readWorkerApiConfig(dir)?.groupIntakeSettingsEnabled,false);
 assert.equal(readWorkerApiConfig({...dir,...group})?.groupIntakeSettingsEnabled,true);
});

test('D1 review dependencies match runtime configuration and default off',()=>{
 const c3={...fixture,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true'};
 const processing={TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true'},data={TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig({...fixture,...data,...processing})?.dataIntakeEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...processing})?.dataProcessingEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data})?.dataIntakeEnabled,true);
 assert.equal(readWorkerApiConfig({...c3,...data})?.dataProcessingEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...processing})?.dataProcessingEnabled,true);
 const lookup={TALAWORKS_WORKER_RECEIPT_LOOKUP_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig({...c3,...data,...processing})?.receiptLookupEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...lookup})?.receiptLookupEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...lookup})?.receiptLookupEnabled,true);
 const applicant={TALAWORKS_WORKER_APPLICANT_PAGES_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig({...c3,...data,...processing})?.applicantPagesEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...applicant})?.applicantPagesEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...applicant})?.applicantPagesEnabled,true);
 const repeat={TALAWORKS_WORKER_REPEAT_STATUS_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig({...c3,...data,...applicant,...processing})?.repeatStatusEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...applicant,...repeat})?.repeatStatusEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...processing,...repeat})?.repeatStatusEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...applicant,...processing,...repeat})?.repeatStatusEnabled,true);
 const pages={TALAWORKS_WORKER_RECEIVED_PAGES_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig({...c3,...data,...processing})?.receivedPagesEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...pages})?.receivedPagesEnabled,false);
 assert.equal(readWorkerApiConfig({...c3,...data,...processing,...pages})?.receivedPagesEnabled,true);
 assert.equal(readWorkerApiConfig({...c3,...data,...processing})?.attachmentPlanningEnabled,false);
});

test('D2 planning requires full data processing review and explicit planning review',()=>{
 const review={TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true'};
 const planning={TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED:'true'};
 assert.equal(readWorkerApiConfig({...fixture,...review})?.attachmentPlanningEnabled,false);
 assert.equal(readWorkerApiConfig({...fixture,...planning})?.attachmentPlanningEnabled,false);
 assert.equal(readWorkerApiConfig({...fixture,...review,...planning})?.attachmentPlanningEnabled,true);
 assert.equal(readWorkerApiConfig({...fixture,...review,...planning,TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'false'})?.attachmentPlanningEnabled,false);
 assert.equal(readWorkerApiConfig({...fixture,...review,...planning,TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true'}),undefined);
});

test('email flows require separate explicit review',()=>{
 for(const [registration,recovery] of [['true','false'],['false','true'],['true','true'],['1','yes']]){
  const result=readWorkerApiConfig({...fixture,TALAWORKS_WORKER_REGISTRATION_REVIEWED:registration,TALAWORKS_WORKER_RECOVERY_REVIEWED:recovery});
  assert.equal(result?.registrationEnabled,registration==='true');
  assert.equal(result?.recoveryEnabled,recovery==='true');
 }
});

test('received confirmation labels require their own review and the full processing chain',()=>{
 const gates=['ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','RECEIVED_CLOSURE'];
 const review=Object.fromEntries(gates.map(g=>['TALAWORKS_WORKER_'+g+'_REVIEWED','true']));
 assert.equal(readWorkerApiConfig({...fixture,...review})?.receivedClosureEnabled,true);
 for(const key of Object.keys(review))assert.equal(readWorkerApiConfig({...fixture,...review,[key]:'false'})?.receivedClosureEnabled,false);
});
