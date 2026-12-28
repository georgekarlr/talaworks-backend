const authorProfile='application/json;profile=talaworks-receipt-authors-v1, application/json';
const applicantHistory=/^\/api\/v1\/data-submissions\/[0-9a-f-]{36}\/history$/i;
const staffDetail=/^\/api\/v1\/organizations\/[0-9a-f-]{36}\/data-received\/[0-9a-f-]{36}\/[0-9a-f-]{36}(\/commands)?$/i;
const titleProfile='application/json;profile=talaworks-submission-titles-v1, application/json';
const listPath=/^\/api\/v1\/(?:data-submissions|data-submission-pages(?:\/[0-9a-f-]{36})?)$/i;

// Adapt successful list and receipt responses. Keep the original request
// and its access checks, status, CORS headers and pagination boundaries.
export function submissionListResponse(request, path, dispatch) {
  const staff=staffDetail.exec(path);
  if ((request.method==='GET'&&applicantHistory.test(path))||
      (staff&&request.method===(staff[1]?'POST':'GET'))) {
    return compatibleResponse(request.headers.get('Accept')===authorProfile,dispatch,true);
  }
  if (request.method !== 'GET' || !listPath.test(path)) return dispatch();
  return compatibleResponse(request.headers.get('Accept') === titleProfile, dispatch);
}

async function compatibleResponse(extended, dispatch, history=false) {
  const response = await dispatch();
  if (response.status !== 200) return response;
  const headers = new Headers(response.headers);
  headers.append('Vary', 'Accept');
  headers.set('Cache-Control', 'no-store');
  if (extended) return new Response(response.body, {status:200, headers});

  // Older clients reject extra keys even when the receipt is valid.
  const payload = await response.json();
  if (history&&Array.isArray(payload?.workflow?.history)) {
    for (const entry of payload.workflow.history) {
      if (entry&&typeof entry==='object') delete entry.author;
    }
  } else if (Array.isArray(payload?.items)) {
    for (const item of payload.items) {
      if (item && typeof item === 'object') delete item.identity;
    }
  }
  for (const key of ['content-length','content-encoding','etag','content-md5']) headers.delete(key);
  return Response.json(payload, {headers});
}
