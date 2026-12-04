import test from 'node:test';
import assert from 'node:assert/strict';
import {runMultipartCleanupCommand} from '../src/ops/multipart-cleanup-command.ts';
import type {CleanupStepResult} from '../src/storage/multipart-cleanup-coordinator.ts';
const sessionId='10000000-0000-4000-8000-000000000001';
const args=['talaworks_managed',sessionId,'--confirm'];
const env={};
const released:CleanupStepResult={status:'released',capacityReleased:true,receipt:{sessionId,released:true,bytes:5000001,revision:2}};
test('requires exactly one session, known storage mode and explicit confirmation before any runtime access',async()=>{
 let calls=0;
 const runner=async()=>{calls++;return released;};
 for(const bad of [[],args.slice(0,2),[...args,'extra'],['other',sessionId,'--confirm'],['byos','all','--confirm'],['byos',sessionId+',other','--confirm'],['byos',sessionId,'--force']]){
  const r=await runMultipartCleanupCommand(bad,env,runner);
  assert.equal(r.exitCode,64);
 }
 const aborted=new AbortController();aborted.abort();
 assert.equal((await runMultipartCleanupCommand(args,env,runner,aborted.signal)).exitCode,1);
 assert.equal(calls,0);
});
test('passes one exact session and mode, and reports only a confirmed release as success',async()=>{
 for(const mode of ['byos','talaworks_managed'] as const){
  const c=new AbortController();let calls=0;
  const r=await runMultipartCleanupCommand([mode,sessionId,'--confirm'],env,async(e,id,m,s)=>{
   calls++;assert.equal(e,env);assert.equal(id,sessionId);assert.equal(m,mode);assert.equal(s,c.signal);return released;
  },c.signal);
  assert.equal(calls,1);assert.deepEqual(r,{exitCode:0,message:'Multipart capacity release confirmed.'});
 }
});
test('partial recovery and absence without release report distinct incomplete outcomes without retry',async()=>{
 for(const status of ['recovered','no_pending_operation','verified_absent'] as const){
  let calls=0;
  const r=await runMultipartCleanupCommand(args,env,async()=>{calls++;return {status,capacityReleased:false};});
  assert.equal(calls,1);assert.equal(r.exitCode,2);assert.match(r.message,/capacity release not confirmed/);
  assert.ok(!r.message.includes(sessionId));
 }
});
test('errors and unexpected result shapes are redacted and fail closed',async()=>{
 const malformed:unknown[]=[null,{...released,providerId:'secret-provider'},{...released,capacityReleased:false},{...released,receipt:{...released.receipt,sessionId:'foreign'}},{...released,receipt:{...released.receipt,bytes:10485761}},{...released,receipt:{...released.receipt,revision:0}},{status:'recovered',capacityReleased:true},{status:'verified_absent',capacityReleased:false,secret:'private'}];
 for(const value of malformed){
  const r=await runMultipartCleanupCommand(args,env,async()=>value as CleanupStepResult);
  assert.equal(r.exitCode,1);assert.ok(!r.message.includes(sessionId));assert.ok(!r.message.includes('secret'));
 }
 let calls=0;
 const r=await runMultipartCleanupCommand(args,env,async()=>{calls++;throw Error('private credentials or provider details');});
 assert.equal(calls,1);assert.equal(r.exitCode,1);assert.ok(!r.message.includes('private credentials'));
});
