import {SignJWT} from 'jose';
import {randomUUID} from 'node:crypto';
import {https,invalid,object,unauthenticated,uuid} from './policy.ts';

export type Transport=(request:Request)=>Promise<Response>;

// Partner backend only. Keep the assertion key and access token off the device.
// The issuer supplies the handoff and its nonce over a trusted server channel.
export async function connectPartner(options:{
  base:string;integrationId:string;redirectUri:string;signingKey:CryptoKey;handoff:string;nonce:string;
  send?:Transport;now?:()=>number;signal?:AbortSignal
}){
  const {base,integrationId,redirectUri,handoff,nonce,signingKey,signal,send=fetch}=options;
  if(https(base).pathname!=='/bridge/v1'||base.includes('?')||!uuid(integrationId)||!uuid(nonce))invalid();
  https(redirectUri);
  const now=Math.floor((options.now??Date.now)()/1000);
  const clientAssertion=await new SignJWT({nonce}).setProtectedHeader({alg:'ES256',typ:'talabridge-client+jwt'})
    .setIssuer(integrationId).setSubject(integrationId).setAudience(base+'/exchange').setJti(randomUUID())
    .setIssuedAt(now).setExpirationTime(now+60).sign(signingKey);
  const response=await send(new Request(base+'/exchange',{method:'POST',redirect:'manual',signal,
    cache:'no-store',credentials:'omit',headers:{'content-type':'application/json'},
    body:JSON.stringify({integrationId,redirectUri,clientAssertion,handoff})}));
  if(!response.ok||response.redirected)unauthenticated();
  const result:unknown=await response.json();
  if(!object(result)||result.tokenType!=='Bearer'||typeof result.accessToken!=='string'||
     !/^[A-Za-z0-9_-]{43}$/.test(result.accessToken))unauthenticated();
  let token=result.accessToken;
  const lifetime=new AbortController();
  function call(path:string,method:string,cancel:AbortSignal,body?:string,key?:string){
    const headers=new Headers({authorization:'Bearer '+token});
    if(body!==undefined)headers.set('content-type','application/json');
    if(key)headers.set('idempotency-key',key);
    return send(new Request(base+path,{method,signal:cancel,cache:'no-store',redirect:'manual',credentials:'omit',headers,body}));
  }
  async function request(path:string,init:{signal:AbortSignal;body?:string;key?:string}){
    if(!token)unauthenticated();
    const [,resource,id,op,attachment,...rest]=path.split('/');
    const write=init.body!==undefined;
    if(path!=='/session'||write){
      if(!path.startsWith('/')||resource!=='applications'||!uuid(id)||rest.length||
        (write?op!=='commands'||attachment!==undefined||!uuid(init.key):
          op!==undefined&&(op!=='results'||!uuid(attachment))))invalid();
    }
    const active=AbortSignal.any([init.signal,lifetime.signal,...(signal?[signal]:[])]);
    active.throwIfAborted();
    const res=await call(path,write?'POST':'GET',active,init.body,init.key);
    active.throwIfAborted();
    if(res.redirected||res.status>=300&&res.status<400)unauthenticated();
    return res;
  }
  async function close(){
    if(!token)return;
    lifetime.abort();
    try{await call('/session','DELETE',AbortSignal.timeout(5000));}finally{token='';}
  }
  return {request,close};
}
