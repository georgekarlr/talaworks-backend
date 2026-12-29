// Only the browser's CORS preflight may be reused. Every actual request
// still goes through the original handler and all of its access checks.
const readPaths = new Set(['/api/v1/capabilities', '/api/v1/organizations']);
const postPaths = new Set(['/api/v1/action-center', '/api/v1/case-activity', '/api/v1/service-directory']);
const received = /^\/api\/v1\/organizations\/[0-9a-f-]{36}\/data-received(?:\/[0-9a-f-]{36}\/[0-9a-f-]{36})?$/;
const origin = 'https://talaworks.ceintelly.com';

const refresh = '/api/v1/auth/device/refresh';
const refreshHeaders = ['content-type','x-talaworks-contract','x-talaworks-device'];
const exactHeaders = values => values?.length === refreshHeaders.length &&
  refreshHeaders.every(h => values.includes(h));

// Extend only the exact handshake already approved by serveDevice. Never
// add a method, header, origin or credential permission to its response.
function approvedRefresh(request, response, requested, allowed) {
  return request.headers.get('access-control-request-method') === 'POST' &&
    response.headers.get('access-control-allow-methods') === 'POST' &&
    response.headers.get('access-control-allow-credentials') === 'true' &&
    response.headers.get('cache-control')?.toLowerCase() === 'no-store' &&
    !response.headers.has('set-cookie') && !request.headers.has('authorization') &&
    !request.headers.has('cookie') && exactHeaders(requested) && exactHeaders(allowed);
}

function navigationRequest(request) {
  const url = new URL(request.url);
  if (url.origin !== 'https://talaworks-api.ceintelly.com' || url.search) return false;
  const method = request.headers.get('access-control-request-method');
  if (method === 'GET') return readPaths.has(url.pathname) || received.test(url.pathname);
  return method === 'POST' && (postPaths.has(url.pathname) || url.href === url.origin + refresh);
}

async function preflight(request, result) {
  const response = await result;
  if (response.status !== 204 || response.headers.get('access-control-allow-origin') !== origin ||
      response.headers.has('access-control-max-age')) return response;
  const methods = response.headers.get('access-control-allow-methods')?.split(',').map(m => m.trim());
  if (!methods?.includes(request.headers.get('access-control-request-method'))) return response;
  const allowed = response.headers.get('access-control-allow-headers')?.toLowerCase().split(',').map(h => h.trim());
  const requested = request.headers.get('access-control-request-headers')?.toLowerCase().split(',').map(h => h.trim()) ?? [];
  if (!requested.length || requested.some(h => !allowed?.includes(h))) return response;
  const deviceRefresh = new URL(request.url).pathname === refresh;
  if (deviceRefresh && !approvedRefresh(request,response,requested,allowed)) return response;
  const headers = new Headers(response.headers);
  // Listing organizations can share a URL with a write. Limit the reuse to the requested method.
  headers.set('access-control-allow-methods', request.headers.get('access-control-request-method'));
  // Keep only this exact, credential-free OPTIONS handshake across short
  // idle periods. The server still verifies every refresh POST independently.
  headers.set('access-control-max-age', deviceRefresh ? '600' : '120');
  return new Response(null, {status: 204, statusText: response.statusText, headers});
}

export function withNavigationPreflight(dispatch) {
  return (request, env, ctx) => {
    const result = dispatch(request, env, ctx);
    if (request.method !== 'OPTIONS' || env.FRONTEND_ORIGIN !== origin ||
        request.headers.get('origin') !== origin || !navigationRequest(request)) return result;
    return preflight(request, result);
  };
}
