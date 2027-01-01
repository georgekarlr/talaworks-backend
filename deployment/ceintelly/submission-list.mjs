import {requestedForm,withForm} from './receipt-form.mjs';

const applicantProfile='application/json;profile=talaworks-applicants-v1, application/json';
const received=/^\/api\/v1\/organizations\/[0-9a-f-]{36}\/data-received(?:-pages(?:\/[0-9a-f-]{36})?)?$/i;
const authorProfile='application/json;profile=talaworks-receipt-authors-v1, application/json';
const applicantHistory=/^\/api\/v1\/data-submissions\/[0-9a-f-]{36}\/history$/i;
const staffDetail=/^\/api\/v1\/organizations\/[0-9a-f-]{36}\/data-received\/[0-9a-f-]{36}\/[0-9a-f-]{36}(\/commands)?$/i;
const titleProfile='application/json;profile=talaworks-submission-titles-v1, application/json';
const listPath=/^\/api\/v1\/(?:data-submissions|data-submission-pages(?:\/[0-9a-f-]{36})?)$/i;

const api='https://talaworks-api.ceintelly.com';
const origin='https://talaworks.ceintelly.com';
const id='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const queue=new RegExp('^/api/v1/organizations/'+id+'/data-received$');
const selection=new RegExp('^application/json;tw-receipt-v1=('+id+')\\.('+id+')$');
const receiptHeader='X-TalaWorks-Receipt';

// Reuse the list's approved GET preflight only. Every selected case still
// goes through the normal detail handler with the original authorization.
function eligible(request,path){
  const h=request.headers;
  return queue.test(path)&&request.url===api+path&&h.get('origin')===origin&&
    h.get('x-talaworks-contract')==='2026-11-30.v1'&&h.has('cf-connecting-ip')&&
    h.get('authorization')?.startsWith('Bearer ')&&!h.has('cookie')&&!h.has('x-talaworks-device');
}

async function negotiated(result,started){
  const response=await result;
  if(response.status!==200||!response.body||response.headers.get('access-control-allow-origin')!==origin||
     response.headers.has('set-cookie'))return response;
  const headers=new Headers(response.headers);
  headers.set(receiptHeader,started===undefined?'select-v1':'detail-v1;ms='+Math.max(0,Date.now()-started));
  headers.append('Access-Control-Expose-Headers',receiptHeader);
  if(started===undefined){
    headers.set('X-TalaWorks-Form','select-v1');
    headers.append('Access-Control-Expose-Headers','X-TalaWorks-Form');
  }
  return new Response(response.body,{status:200,headers});
}

async function selectedReceipt(request,path,accept,dispatch){
  const form=requestedForm(accept);
  const match=form?[accept,form.groupId,form.submissionId]:selection.exec(accept);
  if(!match||!eligible(request,path)){
    return new Response(null,{status:400,headers:{'cache-control':'no-store'}});
  }
  const started=Date.now();
  const headers=new Headers(request.headers);
  headers.set('Accept',applicantProfile);
  const detail=new Request(api+path+'/'+match[1]+'/'+match[2],{headers,signal:request.signal,redirect:'manual'});
  const response=await negotiated(compatibleResponse(true,()=>dispatch(detail)),started);
  if(!form)return response;
  return withForm(response,request,{...form,organizationId:path.split('/')[4]},dispatch);
}

// Adapt successful list and receipt responses. Keep the original request
// and its access checks, status, CORS headers and pagination boundaries.
export function submissionListResponse(request, path, dispatch) {
  const staff=staffDetail.exec(path);
  const accept=request.headers.get('Accept');
  if(request.method==='GET'&&received.test(path)){
    if(accept?.includes('tw-receipt-v1')||accept?.includes(';tw2='))return selectedReceipt(request,path,accept,dispatch);
    if(accept!==applicantProfile)return compatibleResponse(false,dispatch,false,true);
    const headers=new Headers(request.headers);
    headers.set('Accept','application/json;profile=talaworks-closure-v1, application/json');
    const result=compatibleResponse(true,()=>dispatch(new Request(request,{headers})));
    return eligible(request,path)?negotiated(result):result;
  }
  if(staff&&accept===applicantProfile)return compatibleResponse(true,dispatch);
  if ((request.method==='GET'&&applicantHistory.test(path))||
      (staff&&request.method===(staff[1]?'POST':'GET'))) {
    return compatibleResponse(accept===authorProfile,dispatch,true,!!staff);
  }
  if (request.method !== 'GET' || !listPath.test(path)) return dispatch();
  return compatibleResponse(request.headers.get('Accept') === titleProfile, dispatch);
}

async function compatibleResponse(extended, dispatch, history=false, stripApplicant=false) {
  const response = await dispatch();
  if (response.status !== 200 || !response.body) return response;
  const headers = new Headers(response.headers);
  headers.append('Vary', 'Accept');
  headers.set('Cache-Control', 'no-store');
  if (extended&&!stripApplicant) return new Response(response.body, {status:200, headers});

  // Older clients reject extra keys even when the receipt is valid.
  const payload = await response.json();
  if(stripApplicant&&payload&&typeof payload==='object')delete payload.applicant;
  if (history&&!extended&&Array.isArray(payload?.workflow?.history)) {
    for (const entry of payload.workflow.history) {
      if (entry&&typeof entry==='object') delete entry.author;
    }
  } else if (Array.isArray(payload?.items)) {
    for (const item of payload.items) {
      if (item && typeof item === 'object') {
        if(stripApplicant)delete item.applicant;
        else delete item.identity;
      }
    }
  }
  for (const key of ['content-length','content-encoding','etag','content-md5']) headers.delete(key);
  return Response.json(payload, {headers});
}
