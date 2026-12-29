import test from 'node:test';
import assert from 'node:assert/strict';
import {revocationNote} from '../src/http/member-revocation.ts';
import {organizationMethods} from '../src/workers/organization-routes.ts';

const path='/api/v1/organizations/10000000-0000-4000-8000-000000000001/members/10000000-0000-4000-8000-000000000002';
const command={action:'revoke',confirm:true,note:'  QA review — complete  '};
test('member endpoint keeps the existing DELETE and admits only an explicit confirmed POST',()=>{
  assert.deepEqual(organizationMethods(path),['DELETE','POST']);
  assert.equal(organizationMethods(path+'/other'),undefined);
  assert.equal(organizationMethods(path.replace(/[^/]+$/,'unknown')),undefined);
  assert.equal(revocationNote(command),'QA review — complete');
  assert.equal(revocationNote({...command,note:'a'.repeat(500)}).length,500);
});
test('empty, malformed, unconfirmed or oversized audit details cannot dispatch a revocation',()=>{
  for (const input of [{},{...command,actor:'client'},{...command,action:'invite'},
    {...command,confirm:false},{...command,confirm:'true'},{note:'test'},
    ...[null,[],{},0,'',' \n','hidden\0text','a'.repeat(501)].map(note=>({...command,note}))]) {
    assert.throws(()=>revocationNote(input),{status:400,code:'INVALID_REQUEST'});
  }
});
