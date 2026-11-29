import { createServer } from 'node:http';
import type { ServerResponse } from 'node:http';

function json(res: ServerResponse, status: number, body: unknown) {
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
  });
  res.end(JSON.stringify(body));
}

export function createApp() {
  return createServer((req, res) => {
    const path = (req.url ?? '/').split('?')[0];
    if (path === '/health' || path === '/api/v1/health' || path === '/ready') {
      if (req.method !== 'GET') {
        res.setHeader('allow', 'GET');
        return json(res, 405, { error: 'METHOD_NOT_ALLOWED' });
      }
      if (path === '/ready') {
        return json(res, 503, { status: 'not_ready', reason: 'Production dependencies are not configured' });
      }
      return json(res, 200, { status: 'ok', service: 'talaworks-backend', phase: 'foundation' });
    }
    return json(res, 404, { error: 'NOT_FOUND' });
  });
}
