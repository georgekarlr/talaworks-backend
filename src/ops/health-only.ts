import {createApp} from '../http/app.ts';
// Deliberately never construct an online gateway, credential service or storage runtime.
export function createHealthOnlyServer(){
 const server=createApp(undefined,async()=>{throw Error('OFFLINE_DEPLOYMENT_PROBE');});
 server.requestTimeout=15000;
 server.headersTimeout=10000;
 return server;
}
export async function verifyHealthOnly(port:number,http:typeof fetch=fetch){
 if(!Number.isInteger(port)||port<1||port>65535)throw Error('HEALTH_ONLY_UNCONFIRMED');
 const origin='http://127.0.0.1:'+port;
 for(const [path,status,expected] of [
  ['/health',200,{status:'ok',service:'talaworks-backend',phase:'c2-identity'}],
  ['/ready',503,{status:'not_ready'}],
  ['/api/v1/auth/options',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/api/v1/capabilities',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/api/v1/data-submissions/10000000-0000-4000-8000-000000000001/attachment-reservations/10000000-0000-4000-8000-000000000002/multipart',503,{error:'SERVICE_UNAVAILABLE'}]
 ] as const){
  const r=await http(origin+path,{method:path.endsWith('/multipart')?'POST':'GET',redirect:'error',cache:'no-store',signal:AbortSignal.timeout(1500)});
  const body=await r.json();
  if(r.status!==status||r.headers.get('cache-control')!=='no-store'||JSON.stringify(body)!==JSON.stringify(expected))throw Error('HEALTH_ONLY_UNCONFIRMED');
 }
}
