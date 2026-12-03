import test from 'node:test';
import assert from 'node:assert/strict';
import {intakeInput} from '../src/http/group-intake.ts';
const id='10000000-0000-4000-8000-000000000001';
const field={id,label:'Reason',type:'short_text',required:true};
const draft={command:'update_intake',expectedRevision:1,instructions:' Details ',metadataFields:[field]};
test('valid metadata-only settings map to typed RPC and trim text',()=>{
 assert.deepEqual(intakeInput(draft),{p_revision:1,p_command:'update_intake',p_payload:{instructions:'Details',metadataFields:[field]}});
});
test('reject unsupported metadata, duplicate IDs, arbitrary properties and stale-shaped input',()=>{
 for(const input of [{...draft,metadataFields:[field,field]},{...draft,metadataFields:[{...field,type:'file_attachment'}]},{...draft,metadataFields:[{...field,type:['short_text']}]},{...draft,metadataFields:[{...field,required:'yes'}]},{...draft,mode:'files_only'},{...draft,expectedRevision:0}])assert.throws(()=>intakeInput(input));
});
test('eligibility requires scope confirmation and explicit distinct IDs; no email or mixed open mode',()=>{
 const b={command:'update_eligibility',expectedRevision:1,confirmScopeChange:true,mode:'allowlist',applicantPrincipalIds:[id]};
 assert.deepEqual(intakeInput(b).p_payload,{confirmScopeChange:true,mode:'allowlist',applicantPrincipalIds:[id]});
 for(const x of [{...b,confirmScopeChange:false},{...b,mode:['allowlist']},{...b,applicantPrincipalIds:[id,id]},{...b,applicantPrincipalIds:['x@example.invalid']},{...b,mode:'open_authenticated'}])assert.throws(()=>intakeInput(x));
 assert.deepEqual(intakeInput({...b,mode:'open_authenticated',applicantPrincipalIds:[]}).p_payload,{confirmScopeChange:true,mode:'open_authenticated',applicantPrincipalIds:[]});
});
