const titleProfile='application/json;profile=talaworks-submission-titles-v1, application/json';
const listPath=/^\/api\/v1\/(?:data-submissions|data-submission-pages(?:\/[0-9a-f-]{36})?)$/i;

// Only adapt successful, authorized list responses. Keep the original request
// and its access checks, status, CORS headers and pagination boundaries.
export function submissionListResponse(request, path, dispatch) {
  if (request.method !== 'GET' || !listPath.test(path)) return dispatch();
  return listResponse(request.headers.get('Accept') === titleProfile, dispatch);
}

async function listResponse(titles, dispatch) {
  const response = await dispatch();
  if (response.status !== 200) return response;
  const headers = new Headers(response.headers);
  headers.append('Vary', 'Accept');
  headers.set('Cache-Control', 'no-store');
  if (titles) return new Response(response.body, {status:200, headers});

  // Pre-title clients reject extra keys even when the receipt is valid.
  const payload = await response.json();
  if (Array.isArray(payload?.items)) {
    for (const item of payload.items) {
      if (item && typeof item === 'object') delete item.identity;
    }
  }
  for (const key of ['content-length','content-encoding','etag','content-md5']) headers.delete(key);
  return Response.json(payload, {headers});
}
