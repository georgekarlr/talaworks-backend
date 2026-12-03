import test from 'node:test';
import assert from 'node:assert/strict';
import {parseUnifiedForm,validateUnifiedSubmission,type VerifiedAttachment} from '../src/workflow/unified-form.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const name={id:id(1),type:'short_text',label:'Name',description:'Legal name',required:true};
const file={id:id(2),type:'attachment',label:'Proof of residency',description:'Upload a certificate of residency or utility bill.',required:true,minFiles:1,maxFiles:5,maxBytes:10000000,allowedMimeTypes:['application/pdf','image/jpeg']};
const check={id:id(3),type:'checkboxes',label:'Options',description:'Choose applicable options.',required:false,options:[{id:id(4),label:'Option A'},{id:id(5),label:'Option B'}]};
const form={title:'Registration',instructions:'Complete all required fields.',fields:[name,file,check]};
const a:VerifiedAttachment={attachmentId:id(6),fieldId:id(2),bytes:3000,mime:'application/pdf'};
test('unified form preserves configured field order and attachment instructions',()=>{
 assert.deepEqual(parseUnifiedForm(form),form);
 const f=parseUnifiedForm({...form,fields:[{...file,required:false,minFiles:0,maxFiles:null,maxBytes:null}]});
 assert.equal(f.fields[0].type,'attachment');
 assert.deepEqual(parseUnifiedForm(f),f);
});
test('invalid or ambiguous attachment policy and private properties rejected',()=>{
 for(const bad of [{...file,minFiles:0},{...file,maxFiles:0},{...file,maxBytes:0},{...file,minFiles:6},{...file,allowedMimeTypes:[]},{...file,allowedMimeTypes:['application/pdf','application/pdf']},{...file,allowedMimeTypes:['application/exe']},{...file,filename:'private.pdf'}]){
  assert.throws(()=>parseUnifiedForm({...form,fields:[bad]}));
 }
 assert.throws(()=>parseUnifiedForm({...form,fields:[name,name]}));
 assert.throws(()=>parseUnifiedForm({...form,fields:[{...check,options:[check.options[0],check.options[0]]}]}));
});
test('submission binds verified attachments to exact fields and required answers',()=>{
 const f=parseUnifiedForm(form),answers={[id(1)]:'Sample applicant',[id(3)]:[id(4)]};
 assert.deepEqual(validateUnifiedSubmission(f,answers,[a],true),{answers,attachmentCount:1});
 assert.throws(()=>validateUnifiedSubmission(f,answers,[],true));
 assert.throws(()=>validateUnifiedSubmission(f,{},[a],true));
 assert.throws(()=>validateUnifiedSubmission(f,{...answers,[id(2)]:[a.attachmentId]},[a],true));
 assert.throws(()=>validateUnifiedSubmission(f,answers,[a,a],true));
 assert.throws(()=>validateUnifiedSubmission(f,answers,[{...a,fieldId:id(1)}],true));
 assert.throws(()=>validateUnifiedSubmission(f,answers,[{...a,bytes:10000001}],true));
 assert.throws(()=>validateUnifiedSubmission(f,answers,[{...a,mime:'image/png'}],true));
 assert.throws(()=>validateUnifiedSubmission(f,answers,Array.from({length:6},(_,n)=>({...a,attachmentId:id(n+10)})),true));
 assert.deepEqual(validateUnifiedSubmission(f,{},[],false),{answers:{},attachmentCount:0});
});
test('attachment-only form is valid; optional empty complete form is not meaningful',()=>{
 const f=parseUnifiedForm({...form,fields:[file]});
 assert.equal(validateUnifiedSubmission(f,{},[a],true).attachmentCount,1);
 const optional=parseUnifiedForm({...form,fields:[{...file,minFiles:0,required:false,maxFiles:null,maxBytes:null}]});
 assert.throws(()=>validateUnifiedSubmission(optional,{},[],true));
 assert.equal(validateUnifiedSubmission(optional,{},[{...a,bytes:10000001}],true).attachmentCount,1);
});
test('date, number and choice values validated; unknown answers denied',()=>{
 const f=parseUnifiedForm({...form,fields:[{...name,type:'date'},{...name,id:id(7),type:'number'},{...check,type:'select',required:true}]});
 assert.equal(validateUnifiedSubmission(f,{[id(1)]:'2024-02-29',[id(7)]:0,[id(3)]:id(4)},[],true).attachmentCount,0);
 for(const bad of [{[id(1)]:'2025-02-29',[id(7)]:1,[id(3)]:id(4)},{[id(1)]:'2024-02-29',[id(7)]:Infinity,[id(3)]:id(4)},{[id(1)]:'2024-02-29',[id(7)]:1,[id(3)]:id(99)},{[id(1)]:'2024-02-29',[id(7)]:1,[id(3)]:id(4),[id(8)]:'extra'}])assert.throws(()=>validateUnifiedSubmission(f,bad,[],true));
});
