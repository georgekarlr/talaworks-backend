import test from 'node:test';
import assert from 'node:assert/strict';
import {dataIntakeInput} from '../src/http/data-intake.ts';
const id='10000000-0000-4000-8000-000000000001';
test('published rule and draft commands accept only explicit typed values',()=>{
 assert.deepEqual(dataIntakeInput('publish',{expectedRevision:2,repeatPolicy:'after_closure'}),{p_revision:2,p_repeat:'after_closure'});
 assert.deepEqual(dataIntakeInput('create',{ruleVersion:1,idempotencyKey:id}),{p_version:1,p_key:id});
 assert.throws(()=>dataIntakeInput('publish',{expectedRevision:2,repeatPolicy:'concurrent',status:'active'}));
 assert.throws(()=>dataIntakeInput('create',{ruleVersion:1,idempotencyKey:id,applicantId:id}));
});
test('save scalar metadata; submit only saved data and expected revision',()=>{
 assert.deepEqual(dataIntakeInput('command',{command:'save',expectedRevision:1,values:{[id]:0}}),{p_command:'save',p_revision:1,p_values:{[id]:0}});
 assert.deepEqual(dataIntakeInput('command',{command:'submit',expectedRevision:2}),{p_command:'submit',p_revision:2,p_values:null});
 for(const b of [{command:'save',expectedRevision:1,values:{[id]:{a:1}}},{command:'save',expectedRevision:1,values:{[id]:Infinity}},{command:'save',expectedRevision:1,values:{unknown:'x'}},{command:'submit',expectedRevision:2,values:{}},{command:'submit',expectedRevision:0}])assert.throws(()=>dataIntakeInput('command',b));
});

test('discard command carries no metadata or owner override',()=>{
 assert.deepEqual(dataIntakeInput('command',{command:'discard',expectedRevision:2}),{p_command:'discard',p_revision:2,p_values:null});
 assert.throws(()=>dataIntakeInput('command',{command:'discard',expectedRevision:2,values:{}}));
});
