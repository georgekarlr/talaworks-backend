import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';

test('stage output limits follow the published version and final form',async()=>{
 const db=new PGlite(),read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
 const o=id(),g=id(),owner=id(),dest=id(),first=id(),last=id(),draft=id();
 const one=async(sql,args=[])=>(await db.query(sql,args)).rows[0].value;
 const policy={role:'Owner',independent:false,next:'finish',delivery:'required_files'};
 const validate=limits=>db.query('select tw_identity.validate_outcome_v1($1,$2,$3,false)',[o,g,JSON.stringify({outcome:{...policy,...limits}})]);
 try{
  const stage=read('docs/sql/stage-files.sql').split('do $files$')[0];
  const ready=read('docs/sql/d2-output-release-candidate.sql').match(/create function tw_identity\.output_ready_for_release[\s\S]*?\$\$;/)[0];
  await db.exec(read('tests/fixtures/connected-outcomes.sql')+'begin;'+read('docs/sql/interactive-runtime.sql')+
   read('docs/sql/connected-outcomes.sql')+read('docs/sql/stage-activity.sql')+`
   alter table tw_identity.approval_output_rule_versions add destination_id uuid,add slots jsonb;
   create function tw_identity.destination_accepts_new_files(uuid) returns boolean language sql as $$select true$$;
   create table tw_identity.data_intake_gate(singleton boolean,approval_output_enabled boolean,staff_output_transfers_enabled boolean,
     staff_output_pages_enabled boolean,released_output_pages_enabled boolean,approval_output_downloads_enabled boolean);
   insert into tw_identity.data_intake_gate values(true,true,true,true,true,true);
   create table tw_identity.approval_output_reservations(draft_id uuid,destination_id uuid,slot_id uuid,expected_bytes bigint,
    expected_mime text,cleanup_key uuid,committed_at timestamptz,attachment_id uuid,generation int,released_at timestamptz);
   set test.actor='${owner}';
   insert into tw_identity.organizations values('${o}','active');
   insert into tw_identity.groups values('${o}','${g}','paused','${owner}','Example');
   insert into tw_identity.group_grants values('${o}','${g}','${owner}','Owner');
   insert into tw_identity.attachment_destinations values('${o}','${g}','${dest}','talaworks_managed',true,now());
  `+stage+ready+'commit;');
  const form=(key,fallback,outcome)=>({id:key,stage:id(),title:'Step',instructions:'',rules:[],fallback,outcome,
   items:[{id:id(),kind:'short_text',required:true,label:'Name',help:'',choices:[]}]});
  async function publish(version,limits){
   const flow={format:'ordered-v1',forms:[form(first,last,{...policy,checkpoint:true,...limits}),
    form(last,'review',{...policy,delivery:'optional_files',...(version===2?{maxFiles:8,maxBytes:2500000}:{})})]};
   await db.exec(`delete from tw_identity.form_design_v1;
    insert into tw_identity.form_design_v1 values('${o}','${g}',${version},'${JSON.stringify(flow)}');
    insert into tw_identity.intake_rule_versions(org_id,group_id,version,metadata_fields)
    values('${o}','${g}',${version},'[{"id":"68a36f58-301a-4aed-a709-1b85ab82dd30","type":"long_text","label":"Interactive application · v${version}","required":true}]');`);
  }
  await publish(1,{});
  await db.exec(read('docs/sql/stage-output-limits.sql'));
  await db.exec(read('docs/sql/stage-expected-documents.sql'));
  for(const invalid of [{maxFiles:0},{maxFiles:1.5},{maxFiles:'3'},{maxFiles:null},{maxBytes:0},{maxBytes:10000001},
    {maxBytes:0.5},{maxBytes:'100'},{delivery:'status_only',maxFiles:2},{minFiles:2},
    {expectedDocuments:7},{expectedDocuments:' '},{expectedDocuments:'x'.repeat(501)},
    {delivery:'status_only',expectedDocuments:'Permit'}])await assert.rejects(validate(invalid));
  await validate({maxFiles:1});await validate({maxBytes:10000000});
  await publish(2,{maxFiles:2,maxBytes:500000,expectedDocuments:'Business permit\nPayment receipt'});
  const expected=version=>one(`select tw_identity.outcome_for_v1(
   jsonb_populate_record(null::tw_identity.data_submissions,$1))->>'expectedDocuments' as value`,[JSON.stringify({org_id:o,group_id:g,rule_version:version,
    interactive_state:{screen:'review',path:[first]}})]);
  assert.equal(await expected(1),null);
  assert.equal(await expected(2),'Business permit\nPayment receipt');
  const slot=(version,formId)=>one(`select slots->0 as value from tw_identity.stage_outputs_v1(
   jsonb_populate_record(null::tw_identity.data_submissions,$1))`,[JSON.stringify({org_id:o,group_id:g,rule_version:version,
    interactive_state:{screen:'review',path:[formId]}})]);
  const limits=s=>[s.minFiles,s.maxFiles,s.maxBytes];
  assert.deepEqual(limits(await slot(1,first)),[1,5,10000000]);
  assert.deepEqual(limits(await slot(2,last)),[0,8,2500000]);
  const current=await slot(2,first);
  assert.deepEqual(limits(current),[1,2,500000]);
  const release=()=>one('select tw_identity.output_ready_for_release($1,$2,$3) as value',[draft,JSON.stringify([current]),dest]);
  const add=bytes=>db.query("insert into tw_identity.approval_output_reservations values($1,$2,$3,$4,'application/pdf',null,now(),gen_random_uuid(),1,null)",[draft,dest,current.slotId,bytes]);
  assert.equal(await release(),false);
  await add(500001);assert.equal(await release(),false);
  await db.exec('update tw_identity.approval_output_reservations set expected_bytes=500000');
  await add(500000);assert.equal(await release(),true);
  await add(1);assert.equal(await release(),false);
 }finally{await db.close();}
});
