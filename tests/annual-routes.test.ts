import test from 'node:test';
import assert from 'node:assert/strict';
import {organizationMethods} from '../src/workers/organization-routes.ts';
import {allowedRpcPath} from '../src/http/rpc-policy.ts';
test('seat order is an exact organization POST and a session-only RPC',()=>{
 const path='/api/v1/organizations/12345678-1234-4012-8111-123456789012/seat-priority';
 assert.deepEqual(organizationMethods(path),['POST']);
 for(const p of [path+'/',path+'/extra',path.replace('12345678-','../'),path.replace('seat-','%73eat-')]){
  assert.equal(organizationMethods(p),undefined);
 }
 const rpc='/rest/v1/rpc/tw_c2_seat_priority';
 assert.equal(allowedRpcPath(rpc,undefined),false);
 assert.equal(allowedRpcPath(rpc,'session'),true);
 assert.equal(allowedRpcPath(rpc+'_other','session'),false);
});
