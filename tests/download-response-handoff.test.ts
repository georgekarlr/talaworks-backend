import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import type {ServerResponse} from 'node:http';
import {handoffVerifiedDownload} from '../src/http/download-response-handoff.ts';
class Fixture extends EventEmitter{
 destroyed=false;writableEnded=false;writableFinished=false;ends=0;destroys=0;
 private mode:'sync-close'|'finish'|'close'|'stall'|'error'|'throw';
 constructor(mode:'sync-close'|'finish'|'close'|'stall'|'error'|'throw'){super();this.mode=mode;}
 end(_bytes:Uint8Array){
  this.ends++;
  if(this.mode==='throw')throw Error('fixture');
  if(this.mode==='sync-close'){this.emit('close');this.writableEnded=true;this.writableFinished=true;this.emit('finish');}
  else if(this.mode==='finish'){this.writableEnded=true;queueMicrotask(()=>{this.writableFinished=true;this.emit('finish');});}
  else if(this.mode==='close'){this.destroyed=true;this.emit('close');}
  else if(this.mode==='error'){this.emit('error',Error('fixture'));}
  return this;
 }
 destroy(){this.destroys++;this.destroyed=true;this.emit('close');return this;}
 response(){return this as unknown as ServerResponse;}
}
const bytes=Buffer.of(1,2,3);
const listeners=(f:Fixture)=>{for(const e of ['close','finish','error'])assert.equal(f.listenerCount(e),0);};
test('reentrant close during end does not destroy completed response',async()=>{
 const f=new Fixture('sync-close');await handoffVerifiedDownload(f.response(),bytes,new AbortController().signal);
 assert.equal(f.ends,1);assert.equal(f.destroys,0);listeners(f);
});
test('normal asynchronous finish acknowledges handoff and removes listeners',async()=>{
 const f=new Fixture('finish');await handoffVerifiedDownload(f.response(),bytes,new AbortController().signal);
 assert.equal(f.writableFinished,true);assert.equal(f.destroys,0);listeners(f);
});
test('incomplete close, error and thrown end reject without false success',async()=>{
 for(const mode of ['close','error','throw'] as const){
  const f=new Fixture(mode);await assert.rejects(handoffVerifiedDownload(f.response(),bytes,new AbortController().signal));listeners(f);
 }
});
test('stalled handoff abort destroys response and rejects; pre-abort never writes',async()=>{
 const f=new Fixture('stall'),c=new AbortController(),p=handoffVerifiedDownload(f.response(),bytes,c.signal);
 c.abort();await assert.rejects(p);assert.equal(f.destroys,1);listeners(f);
 const other=new Fixture('stall');await assert.rejects(handoffVerifiedDownload(other.response(),bytes,c.signal));assert.equal(other.ends,0);listeners(other);
});
