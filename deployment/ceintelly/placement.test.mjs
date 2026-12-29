import {test} from 'node:test';
import assert from 'node:assert/strict';
import {placementUpdate,nearDatabase} from './placement.mjs';

const region='ap-northeast-1';
const live={region,handlers:['fetch','scheduled'],placement:{}};
const hint={region:'aws:ap-northeast-1'};

test('sends only placement and leaves the input alone',()=>{
  const copy=structuredClone({...live,bindings:[{name:'private'}],tags:['prod']});
  const original=structuredClone(copy);
  const body=placementUpdate(copy);
  assert.deepEqual([...body.keys()],['settings']);
  assert.deepEqual(JSON.parse(body.get('settings')),{placement:hint});
  assert.deepEqual(copy,original);
});

test('a scheduled handler alone or an unverified region cannot enable placement',()=>{
  assert.throws(()=>placementUpdate({...live,handlers:['scheduled']}),/HTTP handler/);
  for(const value of [undefined,'us-west-2','']) {
    assert.throws(()=>placementUpdate({...live,region:value}),/database region/);
  }
});

test('refuses to overwrite different placements',()=>{
  for(const placement of [{mode:'smart'},{hostname:'service.invalid'},{region:'aws:us-east-1'},
      {mode:'targeted',target:[hint,hint]},{mode:'targeted',target:[]}]){
    assert.equal(nearDatabase(placement),false);
    assert.throws(()=>placementUpdate({...live,placement}),/existing placement/);
  }
});

test('recognizes equivalent active settings without writing another version',()=>{
  for(const placement of [hint,{mode:'targeted',...hint},{mode:'targeted',target:[hint]}]) {
    assert.equal(nearDatabase(placement),true);
    assert.equal(placementUpdate({...live,placement}),null);
  }
});
