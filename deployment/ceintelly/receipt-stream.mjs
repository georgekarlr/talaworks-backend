// One optional response profile on a normal saved-device rotation. The
// selectors are three canonical UUIDs, never a URL, credential or operation.
const api='https://talaworks-api.ceintelly.com/api/v1';
const origin='https://talaworks.ceintelly.com';
const profile=/^application\/x-ndjson;tw1=([a-f0-9]{32})\.([a-f0-9]{32})\.([a-f0-9]{32})$/;
const contract='2026-11-30.v1';
const uuid=s=>s.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/,'$1-$2-$3-$4-$5');
const encoder=new TextEncoder();
const frame=value=>encoder.encode(JSON.stringify(value)+'\n');

function approved(response) {
  const h=response.headers;
  return h.get('access-control-allow-origin')===origin &&
    h.get('cache-control')?.split(',').some(s=>s.trim().toLowerCase()==='no-store') &&
    h.get('content-type')?.split(';')[0].trim().toLowerCase()==='application/json';
}

// Large successful records retain the ordinary standalone read. Never
// convert a denied or failed read into a second request.
async function payload(response) {
  if(!response.body)throw Error();
  const reader=response.body.getReader();
  const decoder=new TextDecoder('utf-8',{fatal:true});
  let size=0,text='';
  for(;;){
    const {value,done}=await reader.read();
    if(done)return {status:200,body:JSON.parse(text+decoder.decode())};
    size+=value.byteLength;
    if(size>524288){
      void reader.cancel().catch(()=>{});
      return {status:200,standalone:true};
    }
    text+=decoder.decode(value,{stream:true});
  }
}

async function read(dispatch,request,token,path,signal,detail=false) {
  try{
    // Re-enter the same access, rate-limit and response adapters as a GET
    // from the browser. No cookies, device header or caller-selected headers.
    const headers={origin,authorization:'Bearer '+token,'x-talaworks-contract':contract,
      'cf-connecting-ip':request.headers.get('cf-connecting-ip')};
    if(detail)headers.accept='application/json;profile=talaworks-applicants-v1, application/json';
    // The deployed runtime accepts manual mode. The dispatch is in process
    // and a redirect is rejected below, never followed with the bearer.
    const response=await dispatch(new Request(api+path,{headers,signal,redirect:'manual'}));
    if(response.status!==200 || !approved(response) || response.headers.has('set-cookie')){
      void response.body?.cancel().catch(()=>{});
      return {status:response.status>=400 && response.status<600?response.status:502};
    }
    return await payload(response);
  }catch{return {status:503};}
}

export async function deviceReceipt(request,env,dispatch) {
  // The original handler owns the body, session binding, cookie and errors.
  const started=Date.now();
  const response=await dispatch(request);
  if(request.method!=='POST'||request.url!==api+'/auth/device/refresh'||
     env.FRONTEND_ORIGIN!==origin||request.headers.get('origin')!==origin||
     request.headers.get('x-talaworks-contract')!==contract||
     !request.headers.get('cf-connecting-ip')||request.headers.has('authorization')||
     response.status!==200||!approved(response)||!response.headers.has('set-cookie')||
     response.headers.get('access-control-allow-credentials')!=='true')return response;
  const match=profile.exec(request.headers.get('accept')??'');
  if(!match)return response;
  const [org,group,id]=match.slice(1).map(uuid);
  const path='/organizations/'+org+'/data-received/'+group+'/'+id;
  const session=await response.json();
  const headers=new Headers(response.headers);
  for(const name of ['content-length','content-encoding','etag','content-md5'])headers.delete(name);
  const token=session?.accessToken;
  if(session?.renewalVersion!==2||typeof token!=='string'||!/^[-A-Za-z0-9._~]{20,8192}$/.test(token)||
      session.refreshToken!==undefined)return Response.json(session,{headers});
  headers.set('content-type','application/x-ndjson');
  headers.set('cache-control','no-store, no-transform');
  headers.append('vary','Accept');
  // Measure only the existing rotation through serialization of the first
  // frame. Never expose session data or the duration on an error response.
  const sessionFrame=frame(session);
  const elapsed=Date.now()-started;
  if(Number.isSafeInteger(elapsed)&&elapsed>=0&&elapsed<=60000){
    headers.set('X-TalaWorks-Restore-Ms',String(elapsed));
    headers.append('Access-Control-Expose-Headers','X-TalaWorks-Restore-Ms');
  }
  const cancel=new AbortController();
  const stream=new ReadableStream({
    start(controller){
      // Send the unmodified session immediately. Reads cannot delay its
      // validation or hold the browser's cross-tab lock.
      controller.enqueue(sessionFrame);
    },
    async pull(controller){
      const get=(p,detail)=>read(dispatch,request,token,p,cancel.signal,detail);
      const [organizations,capabilities,detail]=await Promise.all([
        get('/organizations'),get('/capabilities'),get(path,true).then(row=>({row,at:Date.now()}))
      ]);
      if(cancel.signal.aborted)return;
      // Preserve the existing limit on a receipt waiting for workspace checks.
      const age=Date.now()-detail.at;
      const receipt=detail.row.status===200 && (age<0||age>1500)
        ? {status:200,standalone:true} : detail.row;
      controller.enqueue(frame({path,organizations,capabilities,receipt}));
      controller.close();
    },
    cancel(){cancel.abort();}
  });
  return new Response(stream,{headers});
}
