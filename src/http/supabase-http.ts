import {allowedRpcPath} from './rpc-policy.ts';
/** Server-owned Supabase transport. No SQL driver, browser proxy or shared cache. */
export type SupabaseHttpMethod = 'GET' | 'POST' | 'PUT';
const AUTH_ROUTES = new Map<string, SupabaseHttpMethod>([
  ['/auth/v1/user','GET'], ['/auth/v1/token?grant_type=password','POST'],
  ['/auth/v1/token?grant_type=refresh_token','POST'], ['/auth/v1/signup','POST'],
  ['/auth/v1/resend','POST'], ['/auth/v1/verify','POST'], ['/auth/v1/recover','POST'],
  ['/auth/v1/logout?scope=local','POST'], ['/auth/v1/logout?scope=global','POST'],
]);
export function createSupabaseHttp(config: {url:string;publishableKey:string}, http:typeof fetch=fetch) {
  const url=new URL(config.url);
  if ((url.protocol!=='https:' && !(url.protocol==='http:' && ['127.0.0.1','localhost'].includes(url.hostname))) ||
      url.username || url.password || url.search || url.hash || url.pathname!=='/') throw Error('Invalid auth service URL');
  const key=config.publishableKey;
  if (!key || !/^[A-Za-z0-9_.-]+$/.test(key)) throw Error('Use a publishable or legacy anonymous key');
  if (!key.startsWith('sb_publishable_')) {
    try {
      if(key.split('.').length!==3 || JSON.parse(Buffer.from(key.split('.')[1],'base64url').toString()).role!=='anon') throw Error();
    } catch { throw Error('Use an anonymous legacy key'); }
  }
  return async (path:string, token:string|undefined, body:unknown, method:SupabaseHttpMethod):Promise<Response> => {
    const authAllowed=AUTH_ROUTES.get(path)===method || (path==='/auth/v1/user' && method==='PUT');
    const rpcAllowed=method==='POST' && allowedRpcPath(path, token);
    if(!authAllowed&&!rpcAllowed) throw Error('Unsupported Supabase operation');
    const response=await http(url.origin+path,{
      method,headers:{apikey:key,...(token?{authorization:'Bearer '+token}:{}),'content-type':'application/json'},
      ...(body===undefined?{}:{body:JSON.stringify(body)}),
      signal:AbortSignal.timeout(10000),redirect:'manual',cache:'no-store',
    });
    // Workers with earlier compatibility dates do not implement redirect:error.
    // Manual mode never follows a redirect; reject all 3xx before parsing data.
    if(response.status>=300&&response.status<400){
      try{await response.body?.cancel();}catch{/* Do not expose provider response. */}
      throw Error('Unexpected Supabase redirect');
    }
    return response;
  };
}
