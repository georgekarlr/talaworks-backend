// An explicit cold selection can carry the signed form read on the same
// connection. These three identifiers are data only, never a path or command.
const selector=/^application\/x-ndjson;tw2=([a-f0-9]{32})\.([a-f0-9]{32})\.([a-f0-9]{32})$/;
const uuid=s=>s.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/,'$1-$2-$3-$4-$5');
const pathField='68a36f58-301a-4aed-a709-1b85ab82dd30';
const origin='https://talaworks.ceintelly.com';
const encoder=new TextEncoder();
const frame=value=>encoder.encode(JSON.stringify(value)+'\n');
const positive=n=>Number.isSafeInteger(n)&&n>0;
export function requestedForm(accept){
  const match=selector.exec(accept);
  if(!match)return;
  const [,group,id,receipt]=match;
  return {groupId:uuid(group),submissionId:uuid(id),receiptId:uuid(receipt)};
}

function approved(response){
  const h=response.headers;
  return h.get('access-control-allow-origin')===origin&&!h.has('set-cookie')&&
    h.get('cache-control')?.split(',').some(v=>v.trim().toLowerCase()==='no-store')&&
    h.get('content-type')?.split(';')[0].trim().toLowerCase()==='application/json';
}

function interactive(row,target){
  return row?.organizationId===target.organizationId&&row.groupId===target.groupId&&
    row.submissionId===target.submissionId&&row.receiptId===target.receiptId&&
    row.status==='submitted'&&typeof row.submittedAt==='string'&&Number.isFinite(Date.parse(row.submittedAt))&&
    positive(row.revision)&&positive(row.ruleVersion)&&[undefined,'data_only','files'].includes(row.intakeMode)&&
    typeof row.values?.[pathField]==='string';
}

async function readForm(dispatch,request,row,signal){
  // Re-enter the ordinary staff handler with its own access, revision and
  // rate checks. No caller-provided body, method or additional flags.
  const {organizationId,groupId,submissionId,revision:expectedRevision}=row;
  const command={organizationId,groupId,submissionId,expectedRevision,action:'read',staffWorkspace:true,
    formUpdates:true,retries:true,followUps:true,...(row.intakeMode==='files'?{documents:true}:{})};
  const headers=new Headers({'content-type':'application/json'});
  for(const name of ['origin','authorization','cf-connecting-ip','x-talaworks-contract'])
    headers.set(name,request.headers.get(name));
  try{
    const result=await dispatch(new Request('https://talaworks-api.ceintelly.com/api/v1/form-runtime',
      {method:'POST',headers,body:JSON.stringify(command),redirect:'manual',signal}));
    if(result.status!==200||!approved(result)){
      void result.body?.cancel().catch(()=>{});
      return {status:result.status>=400&&result.status<600?result.status:502};
    }
    const body=await result.json();
    if(body?.organizationId!==organizationId||body.groupId!==groupId||body.submissionId!==submissionId||
       body.revision!==expectedRevision||body.ruleVersion!==row.ruleVersion)return {status:502};
    return {status:200,body};
  }catch{return {status:503};}
}

export async function withForm(response,request,target,dispatch){
  if(response.status!==200||!approved(response)||!response.headers.has('X-TalaWorks-Receipt'))return response;
  const original=await response.arrayBuffer();
  let detail;
  try{detail=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(original));}catch{/* Keep the original contract error. */}
  const headers=new Headers(response.headers);
  if(!interactive(detail?.submission,target)||request.signal.aborted)
    return new Response(original,{headers});
  for(const h of ['content-length','content-encoding','etag','content-md5'])headers.delete(h);
  headers.set('content-type','application/x-ndjson');
  headers.set('cache-control','no-store, no-transform');
  const cancel=new AbortController();
  const signal=AbortSignal.any([cancel.signal,request.signal]);
  const stream=new ReadableStream({
    start(controller){
      controller.enqueue(frame(detail));
      // End the second frame independently. An unavailable conversation or
      // form must never prevent the first receipt from reaching the browser.
      void readForm(dispatch,request,detail.submission,signal).then(result=>{
        if(cancel.signal.aborted)return;
        controller.enqueue(frame(result));
        controller.close();
      });
    },
    cancel(){cancel.abort();}
  });
  return new Response(stream,{headers});
}
