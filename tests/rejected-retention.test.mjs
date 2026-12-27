import test from 'node:test';
import assert from 'node:assert/strict';
import {createHmac,randomUUID} from 'node:crypto';
import {runRetention} from '../deployment/document-edits/retention.mjs';

for(const result of ['idle','untrusted','unknown','verified_absent']){
 test('rejected retention '+result,async()=>{
  const env={TALAWORKS_GROUP_STORAGE_RELEASE:'guided-v1',SUPABASE_URL:'https://example.supabase.co',
   SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',TALAWORKS_OWNER_FILE_PROOF:'ff'.repeat(32)};
  for(const key of ['API','PUBLIC_API','ATTACHMENT_PLANNING','DATA_INTAKE','DATA_PROCESSING'])env['TALAWORKS_WORKER_'+key+'_REVIEWED']='true';
  const target={organizationId:randomUUID(),objectId:randomUUID(),destinationId:randomUUID(),reservationId:randomUUID(),
    generation:'generation',job:randomUUID(),digest:'aa'.repeat(32),status:'pending'};
  const calls=[],nonces=new Set();
  const http=async(url,{body})=>{
   const {p_body,p_mac}=JSON.parse(body),cmd=JSON.parse(p_body);
   assert.equal(p_mac,createHmac('sha256',Buffer.from(env.TALAWORKS_OWNER_FILE_PROOF,'hex')).update('rejected-retention-v1\n'+p_body).digest('hex'));
   assert(!nonces.has(cmd.nonce));nonces.add(cmd.nonce);
   calls.push(cmd.action);
   if(cmd.action==='claim')return Response.json(result==='idle'||calls.length>1?{status:'idle'}:target);
   assert.equal(cmd.digest,target.digest);assert.equal(cmd.job,target.job);
   return Response.json({status:'released'});
  };
  const job=runRetention(env,{managedKey:()=>({}),matchesManagedBucket:()=>result!=='untrusted',
   documentRemovalStore:config=>({removeAndVerifyAbsent:async req=>{
    assert.equal(config.prefix,'org-'+target.organizationId+'/');
    assert.equal(req.generation,target.generation);assert.equal(req.cleanupKey,target.job);
    calls.push('verify');return result;
   }})},http);
  if(result==='untrusted')await assert.rejects(job);else await job;
  assert.deepEqual(calls,result==='verified_absent'?['claim','verify','finish','claim']:result==='unknown'?['claim','verify']:['claim']);
 });
}
