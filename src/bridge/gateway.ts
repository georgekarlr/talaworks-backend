import {nativeVersion} from './management.ts';
import {https,invalid,object,uuid} from './policy.ts';
import type {Transport} from './partner.ts';

type Gateway={origin:string;site:string;service:Transport};
const commands=/^\/api\/v1\/organizations\/([0-9a-f-]+)\/talabridge$/;
const headerNames=['authorization','content-type','x-talaworks-contract'];
const reject=()=>new Response(null,{status:403,headers:{'cache-control':'no-store'}});

// Wrap the existing API after native capability projection. Accept only a private,
// operator-bound service. Never forward native credentials to a partner application.
export function withPartnerManagement(native:Transport,config?:Gateway):Transport{
  if(!config)return native;
  const {origin,site,service}=config;
  for(const value of [origin,site])if(https(value+'/').origin!==value)invalid();
  return async request=>{
    const url=new URL(request.url);
    if(url.origin!==origin)return native(request);
    if(request.method==='GET'&&request.url===origin+'/api/v1/capabilities'){
      const response=await native(request);
      if(response.status!==200||response.redirected)return response;
      const body:unknown=await response.json();
      if(!object(body)||body.contractVersion!==nativeVersion||!object(body.capabilities))
        return Response.json({error:'unavailable'},{status:503,headers:{'cache-control':'no-store'}});
      const headers=new Headers(response.headers);
      for(const name of ['content-length','content-encoding','etag','last-modified'])headers.delete(name);
      headers.set('cache-control','private, no-store');
      return Response.json({...body,capabilities:{...body.capabilities,talaBridgeManagement:true}},{headers});
    }
    const match=url.pathname.match(commands);
    if(!match)return native(request);
    if(!uuid(match[1])||url.search||url.hash||request.headers.has('cookie')||
      request.headers.get('origin')!==site)return reject();
    const headers=new Headers({'access-control-allow-origin':site,'cache-control':'private, no-store',
      'vary':'Origin','x-content-type-options':'nosniff','referrer-policy':'no-referrer'});
    if(request.method==='OPTIONS'){
      if(request.headers.get('access-control-request-method')!=='POST'||
        request.headers.get('access-control-request-headers')?.split(',').some(h=>!headerNames.includes(h.trim().toLowerCase())))
        return reject();
      headers.set('access-control-allow-headers',headerNames.join(', '));
      headers.set('access-control-allow-methods','POST');
      return new Response(null,{status:204,headers});
    }
    if(request.method!=='POST'||!request.body||request.headers.get('x-talaworks-contract')!==nativeVersion)return reject();
    const selected=new Headers();
    for(const name of headerNames){
      const value=request.headers.get(name);
      if(!value)return reject();
      selected.set(name,value);
    }
    try{
      const target=new Request(request.url,{method:'POST',headers:selected,body:request.body,
        redirect:'manual',signal:request.signal,duplex:'half'} as RequestInit);
      const response=await service(target);
      if(response.redirected||response.status>=300&&response.status<400||
        response.headers.get('content-type')?.split(';')[0]!=='application/json')throw Error();
      headers.set('content-type','application/json');
      return new Response(response.body,{status:response.status,headers});
    }catch{return Response.json({error:'unavailable'},{status:503,headers});}
  };
}
