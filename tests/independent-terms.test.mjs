import test from 'node:test';
import assert from 'node:assert/strict';
import {periodRequests} from '../deployment/ceintelly/independent-terms.mjs';

const scope='owned';
const policy={scope,app:'talaworks',sku:'TW_DATABASE',revision:1,maxYears:5,coverageYears:10};
const selection={action:'extend',years:3,quantity:1,sku:policy.sku,targets:['a']};
const target={scope,sku:policy.sku,through:'2027-04-12T09:00:00Z',anniversary:null};
const eligible=new Map([['a',target],['b',{...target,through:'2028-02-01T09:00:00Z'}]]);

test('each selected unit keeps its own anniversary and quantity',()=>{
  const requests=periodRequests(scope,{...selection,quantity:2,targets:['a','b']},policy,eligible);
  assert.deepEqual(requests.map(r=>r.p_through),[target.through,eligible.get('b').through]);
  assert.equal(requests[1].count,1);
  assert.equal(periodRequests(scope,{...selection,action:'new',quantity:2,targets:[]},policy,eligible)[0].count,2);
});
test('invalid years, scope, target and duplicates fail closed',()=>{
  for(const patch of [{years:0},{years:1.5},{years:6},{quantity:2,targets:['a','a']},{targets:['x']}]){
    assert.throws(()=>periodRequests(scope,{...selection,...patch},policy,eligible));
  }
  assert.throws(()=>periodRequests('other',selection,policy,eligible));
  assert.throws(()=>periodRequests(scope,selection,policy,new Map([['a',{...target,scope:'other'}]])));
});
