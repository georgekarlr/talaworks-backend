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

test('payment history is a scoped authenticated read only',()=>{
 const path='/api/v1/organizations/12345678-1234-4012-8111-123456789012/annual-payment';
 assert.deepEqual(organizationMethods(path),['GET']);
 for(const p of [path+'/',path+'/settle',path+'?owner=other',path+'/checkout'])
  assert.equal(organizationMethods(p),undefined);
 const name='/rest/v1/rpc/tw_c2_annual_payment_status';
 assert.equal(allowedRpcPath(name,undefined),false);
 assert.equal(allowedRpcPath(name,'session'),true);
 for(const fn of ['annual_checkout_step_v1','settle_annual_checkout_v1','tw_payment_confirmed_event_v4'])
  assert.equal(allowedRpcPath('/rest/v1/rpc/'+fn,'session'),false);
});

test('the former owner checkout route is unavailable even for a valid organization',()=>{
 const path='/api/v1/organizations/12345678-1234-4012-8111-123456789012/annual-checkout';
 assert.equal(organizationMethods(path),undefined);
 for(const p of [path+'/',path+'/settle',path+'?owner=other',path.replace('12345678-','../'),path.replace('annual-','%61nnual-')])
  assert.equal(organizationMethods(p),undefined);
 for(const fn of ['owner_command_v1','process_v1'])
  assert.equal(allowedRpcPath('/rest/v1/rpc/'+fn,'session'),false);
});
