// Candidate buffered-response handoff, not external client delivery proof.
// workerd can emit close synchronously inside end() before updating its
// writableFinished flag. Do not destroy a response in that reentrant event.
import type {ServerResponse} from 'node:http';
const failure=()=>Error('ATTACHMENT_RESPONSE_UNAVAILABLE');
export function handoffVerifiedDownload(res:ServerResponse,bytes:Uint8Array,signal:AbortSignal):Promise<void>{
 return new Promise((resolve,reject)=>{
  let ending=false,destroying=false,closed=false,finished=false,errored=false,settled=false;
  const clear=()=>{
   res.off('close',onClose);res.off('finish',onFinish);res.off('error',onError);
   signal.removeEventListener('abort',onAbort);
  };
  const complete=(ok:boolean)=>{
   if(settled)return;settled=true;clear();
   if(ok)resolve();else reject(failure());
  };
  const check=()=>{
   if(ending||destroying||settled)return;
   if(errored){complete(false);return;}
   if(finished||res.writableFinished===true){complete(true);return;}
   if(signal.aborted){
    // Destruction is best effort, not proof of remote cessation. The edge
    // independently rejects incomplete bytes and the distributed lease
    // must not be settled solely from this local handoff outcome.
    destroying=true;
    try{res.destroy();}catch{}
    finally{destroying=false;complete(false);}
    return;
   }
   if(closed||res.destroyed===true)complete(false);
  };
  const onClose=()=>{closed=true;check();};
  const onFinish=()=>{finished=true;check();};
  const onError=()=>{errored=true;check();};
  const onAbort=()=>check();
  res.once('close',onClose);res.once('finish',onFinish);res.once('error',onError);
  signal.addEventListener('abort',onAbort,{once:true});
  if(signal.aborted||res.destroyed||res.writableEnded){complete(false);return;}
  ending=true;
  try{res.end(bytes);}catch{errored=true;}
  finally{ending=false;check();}
 });
}
