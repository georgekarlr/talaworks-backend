import test from 'node:test';
import assert from 'node:assert/strict';
import {dataProcessingInput} from '../src/http/data-processing.ts';
test('activation requires explicit confirmation and revision',()=>{
 assert.deepEqual(dataProcessingInput('control',{command:'open',expectedRevision:3,confirm:true}),{p_revision:3,p_command:'open',p_confirm:true});
 for(const b of [{command:'open',expectedRevision:3,confirm:false},{command:'archive',expectedRevision:3,confirm:true},{command:'open',expectedRevision:0,confirm:true}])assert.throws(()=>dataProcessingInput('control',b));
});
test('staff commands require reason and prohibit arbitrary transitions/metadata',()=>{
 assert.deepEqual(dataProcessingInput('staff',{command:'approve',expectedRevision:3,reason:' Reviewed '}),{p_revision:3,p_command:'approve',p_reason:'Reviewed'});
 for(const b of [{command:'reject',expectedRevision:3,reason:' '},{command:'close',expectedRevision:3,reason:'Done',values:{}},{command:'release',expectedRevision:3,reason:'Done'}])assert.throws(()=>dataProcessingInput('staff',b));
});
