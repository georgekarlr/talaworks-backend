const applicantProfile='application/json;profile=talaworks-applicants-v1, application/json';
const received=/^\/api\/v1\/organizations\/[0-9a-f-]{36}\/data-received(?:-pages(?:\/[0-9a-f-]{36})?)?$/i;
const authorProfile='application/json;profile=talaworks-receipt-authors-v1, application/json';
const applicantHistory=/^\/api\/v1\/data-submissions\/[0-9a-f-]{36}\/history$/i;
const staffDetail=/^\/api\/v1\/organizations\/[0-9a-f-]{36}\/data-received\/[0-9a-f-]{36}\/[0-9a-f-]{36}(\/commands)?$/i;
const titleProfile='application/json;profile=talaworks-submission-titles-v1, application/json';
const listPath=/^\/api\/v1\/(?:data-submissions|data-submission-pages(?:\/[0-9a-f-]{36})?)$/i;

// Adapt successful list and receipt responses. Keep the original request
// and its access checks, status, CORS headers and pagination boundaries.
export function submissionListResponse(request, path, dispatch) {
  const staff=staffDetail.exec(path);
  const accept=request.headers.get('Accept');
  if(request.method==='GET'&&received.test(path)){
    if(accept!==applicantProfile)return compatibleResponse(false,dispatch,false,true);
    const headers=new Headers(request.headers);
    headers.set('Accept','application/json;profile=talaworks-closure-v1, application/json');
    return compatibleResponse(true,()=>dispatch(new Request(request,{headers})));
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
