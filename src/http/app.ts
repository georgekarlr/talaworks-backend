import { createServer } from 'node:http';
import type { IncomingMessage, ServerResponse } from 'node:http';
import { ApiError, createGateway } from './gateway.ts';
import type { OnlineConfig } from './gateway.ts';

function json(res: ServerResponse, status: number, body: unknown) {
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' });
  res.end(JSON.stringify(body));
}
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function id(value: unknown): string {
  if (typeof value !== 'string' || !uuid.test(value)) throw new ApiError(400, 'INVALID_ID');
  return value;
}
function str(value: unknown, max: number, allowEmpty = false) {
  if (typeof value !== 'string' || value.length > max || (!allowEmpty && !value.trim())) throw new ApiError(400, 'INVALID_REQUEST');
  return value.trim();
}
async function body(req: IncomingMessage): Promise<Record<string, unknown>> {
  if (!(req.headers['content-type'] ?? '').toLowerCase().startsWith('application/json')) throw new ApiError(415, 'JSON_REQUIRED');
  let size = 0; const chunks: Buffer[] = [];
  for await (const chunk of req) {
    const b = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk); size += b.length;
    if (size > 16384) throw new ApiError(413, 'REQUEST_TOO_LARGE'); chunks.push(b);
  }
  try {
    const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error();
    return parsed;
  } catch { throw new ApiError(400, 'INVALID_JSON'); }
}
function bearer(req: IncomingMessage) {
  const header = req.headers.authorization ?? '';
  if (!/^Bearer [A-Za-z0-9._~-]{20,8192}$/.test(header)) throw new ApiError(401, 'SIGN_IN_REQUIRED');
  return header.slice(7);
}
const methods: Record<string,string> = {
  '/api/v1/auth/sign-in':'POST', '/api/v1/auth/sign-out':'POST', '/api/v1/me':'GET',
  '/api/v1/organizations':'GET, POST', '/api/v1/groups':'GET, POST',
  '/api/v1/intake':'GET', '/api/v1/submissions':'GET, POST',
  '/api/v1/submission':'GET', '/api/v1/submission/actions':'POST', '/api/v1/submission/events':'GET',
};
export function createApp(config?: OnlineConfig, fetcher: typeof fetch = fetch) {
  const gateway = config ? createGateway(config, fetcher) : null;
  return createServer(async (req, res) => {
    try {
      const parsed = new URL(req.url ?? '/', 'http://localhost');
      const path = parsed.pathname, method = req.method ?? 'GET';
      const origin = req.headers.origin;
      if (origin && config?.allowedOrigin === origin) {
        res.setHeader('access-control-allow-origin', origin);
        res.setHeader('vary','Origin');
        res.setHeader('access-control-allow-headers','authorization, content-type');
        res.setHeader('access-control-allow-methods','GET, POST, OPTIONS');
      }
      if (method === 'OPTIONS') {
        return json(res, origin && config?.allowedOrigin === origin ? 204 : 403, {});
      }
      if (['/health','/api/v1/health','/ready'].includes(path)) {
        if (method !== 'GET') { res.setHeader('allow','GET'); return json(res,405,{error:'METHOD_NOT_ALLOWED'}); }
        if (path === '/ready') {
          const ready = gateway ? await gateway.ready().catch(() => false) : false;
          return json(res,ready ? 200 : 503,{status:ready ? 'ready' : 'not_ready'});
        }
        return json(res,200,{status:'ok',service:'talaworks-backend',phase:'online-foundation'});
      }
      if (!methods[path] || !gateway) return json(res, gateway || !methods[path] ? 404 : 503, {error: gateway || !methods[path] ? 'NOT_FOUND' : 'SERVICE_UNAVAILABLE'});
      if (!methods[path].split(', ').includes(method)) {res.setHeader('allow', methods[path]); return json(res,405,{error:'METHOD_NOT_ALLOWED'});}
      if (origin && config?.allowedOrigin && origin !== config.allowedOrigin) throw new ApiError(403,'ACCESS_DENIED');
      if (path === '/api/v1/auth/sign-in') {
        const b = await body(req);
        // Password must not be trimmed or logged.
        if (typeof b.password !== 'string' || !b.password || b.password.length > 1024) throw new ApiError(400,'INVALID_REQUEST');
        return json(res,200,await gateway.signIn(str(b.email,254),b.password));
      }
      const token = bearer(req); const user = await gateway.verify(token);
      if (path === '/api/v1/me') return json(res,200,user);
      if (path === '/api/v1/auth/sign-out') {await gateway.signOut(token); return json(res,200,{status:'signed_out'});}
      const q = parsed.searchParams;
      const b = method === 'POST' ? await body(req) : {};
      let name: string, args: Record<string, unknown> = {};
      switch(path) {
        case '/api/v1/organizations':
          name = method === 'GET' ? 'tw_list_organizations' : 'tw_create_organization';
          if (method === 'POST') args = {p_name:str(b.name,120)};
          break;
        case '/api/v1/groups':
          name = method === 'GET' ? 'tw_list_groups' : 'tw_create_group';
          args = method === 'GET' ? {p_org:id(q.get('orgId'))} : {p_org:id(b.organizationId),p_name:str(b.name,120),p_description:str(b.description ?? '',2000,true),p_shared:b.shared === true};
          break;
        case '/api/v1/intake':
          name='tw_get_intake'; args={p_group:id(q.get('groupId'))}; break;
        case '/api/v1/submissions':
          if (method === 'GET') {
            const mode=q.get('mode') ?? 'mine';
            if (mode !== 'mine' && mode !== 'received') throw new ApiError(400,'INVALID_REQUEST');
            args={p_mode:mode,p_org:mode === 'received' ? id(q.get('orgId')) : null}; name='tw_list_submissions';
          } else {name='tw_submit';args={p_group:id(b.groupId),p_request:id(b.requestId),p_title:str(b.title,120),p_details:str(b.details,8000)};}
          break;
        case '/api/v1/submission': name='tw_get_submission';args={p_case:id(q.get('submissionId'))};break;
        case '/api/v1/submission/events': name='tw_case_events';args={p_case:id(q.get('submissionId'))};break;
        case '/api/v1/submission/actions':
          if (!['start_review','approve','reject','complete'].includes(String(b.action)) || !Number.isSafeInteger(b.revision) || Number(b.revision)<0) throw new ApiError(400,'INVALID_REQUEST');
          name='tw_case_action';args={p_case:id(b.submissionId),p_action:b.action,p_revision:b.revision,p_reason:str(b.reason ?? '',1000,true)};break;
        default: throw new ApiError(404,'NOT_FOUND');
      }
      const data=await gateway.rpc(name,token,args);
      if ((path === '/api/v1/intake' || path === '/api/v1/submission') && (data === null || (Array.isArray(data) && !data.length))) throw new ApiError(404,'NOT_FOUND');
      return json(res,method === 'POST' && ['/api/v1/organizations','/api/v1/groups','/api/v1/submissions'].includes(path)?201:200,data);
    } catch (error) {
      if (res.headersSent || res.destroyed) return;
      const e = error instanceof ApiError ? error : new ApiError(500,'REQUEST_FAILED');
      return json(res,e.status,{error:e.code});
    }
  });
}
