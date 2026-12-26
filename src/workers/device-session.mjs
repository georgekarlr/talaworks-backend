// The browser stores a public selector. The refresh credential is held only
// in a host-only authenticated cookie, bound to that selector and origin.

const deviceSelector = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const deviceActions = new Set(['sign-in','refresh','sign-out']);
const deviceFields = ['principalId','sessionId','identityId','issuer'];
function validDeviceBinding(value) {
  return deviceFields.every(key=>typeof value[key]==='string' && value[key].length>0);
}
function activeNativeSession({user,principal,session,identities}){
  const matches=identities.filter(i=>i.identityId===session.activeIdentityId);
  return user.id===principal.principalId && principal.accountState==='active' &&
    session.principalId===user.id && session.authMethod==='native_tala' &&
    matches.length===1 && matches[0].principalId===user.id && matches[0].status==='active' &&
    matches[0].issuer===session.providerIssuer && matches[0].providerKind===session.authMethod;
}
export function deviceAction(path) {
  const action=path.slice('/api/v1/auth/device/'.length);
  return path.startsWith('/api/v1/auth/device/') && deviceActions.has(action) ? action : null;
}
export function deviceEnabled(env) {
  return env.TALAWORKS_WORKER_SESSION_REVIEWED==='true' &&
    typeof env.TALAWORKS_DEVICE_KEY==='string' && /^[a-f0-9]{64}$/.test(env.TALAWORKS_DEVICE_KEY);
}
async function deviceVault(secret,name,frontend){
  const key=await crypto.subtle.importKey('raw',Uint8Array.from(secret.match(/../g),p=>parseInt(p,16)),'AES-GCM',false,['encrypt','decrypt']);
  const additionalData=new TextEncoder().encode('TalaWorks/device/v2:'+frontend+':'+name);
  return {
    async seal(data){
      const iv=crypto.getRandomValues(new Uint8Array(12));
      const bytes=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData},key,new TextEncoder().encode(JSON.stringify(data)));
      return btoa(String.fromCharCode(...iv,...new Uint8Array(bytes)));
    },
    async open(header){
      const matches=header.split(';').map(v=>v.trim()).filter(v=>v.startsWith(name+'='));
      if(matches.length!==1||matches[0].length>3900)throw Error();
      const bytes=Uint8Array.from(atob(matches[0].slice(name.length+1)),c=>c.charCodeAt(0));
      const raw=await crypto.subtle.decrypt({name:'AES-GCM',iv:bytes.slice(0,12),additionalData},key,bytes.slice(12));
      const saved=JSON.parse(new TextDecoder().decode(raw));
      // "until" describes the last access token only. After a tab sleeps,
      // the provider must still rotate the refresh token and match every
      // saved binding before this device can receive new access.
      if(!Number.isSafeInteger(saved.until)||saved.until<=0||!validDeviceBinding(saved)||!saved.refreshToken)throw Error();
      return saved;
    }
  };
}
// Called only after the direct Worker host, public mode and origin checks.
export async function serveDevice(request,env,frontend,identity,action,limit,normalize){
  const headers=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff','vary':'Origin'});
  const reply=(status,body)=>Response.json(body,{status,headers});
  const deny=(status=401,error='SIGN_IN_REQUIRED')=>reply(status,{error});
  if(request.headers.get('origin')!==frontend)return deny(403,'ACCESS_DENIED');
  headers.set('access-control-allow-origin',frontend);
  headers.set('access-control-allow-credentials','true');
  if(!deviceEnabled(env)||!identity?.credentials||!identity?.gateway)return deny(503,'SERVICE_UNAVAILABLE');
  const allowed=['content-type','x-talaworks-contract','x-talaworks-device'];
  if(action==='sign-out')allowed.push('authorization');
  if(request.method==='OPTIONS'){
    const requested=(request.headers.get('access-control-request-headers')||'').toLowerCase().split(',').map(x=>x.trim()).filter(Boolean);
    if(request.headers.get('access-control-request-method')!=='POST'||requested.some(k=>!allowed.includes(k)))return deny(403,'ACCESS_DENIED');
    headers.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');
    headers.set('access-control-allow-methods','POST');
    headers.set('access-control-allow-headers',allowed.join(', '));
    return new Response(null,{status:204,headers});
  }
  if(request.method!=='POST')return deny(405,'METHOD_NOT_ALLOWED');
  const selector=request.headers.get('x-talaworks-device');
  if(!deviceSelector.test(selector)||request.headers.get('x-talaworks-contract')!=='2026-11-30.v1')return deny(400,'INVALID_REQUEST');
  const name='__Host-tw-'+selector;
  // A session cookie has no persistent lifetime. Only explicit deletion sets Max-Age.
  const setCookie=value=>headers.set('set-cookie',name+'='+value+'; Path=/; '+
    (value?'':'Max-Age=0; ')+'HttpOnly; Secure; SameSite=Strict');
  if(action==='sign-out')setCookie('');
  const limited=await limit(request,env,'auth');
  if(limited!=='allowed')return limited==='limited'?deny(429,'TRY_AGAIN_LATER'):deny(503,'SERVICE_UNAVAILABLE');
  const input=await normalize(request);
  if('status' in input)return deny(input.status,input.code);
  const body=await input.request.json().catch(()=>null);
  if(!body||typeof body!=='object'||Array.isArray(body)||action!=='sign-in'&&Object.keys(body).length)return deny(400,'INVALID_REQUEST');
  const {gateway,credentials}=identity;
  let issued;
  try{
    if(action==='sign-out'){
      const token=request.headers.get('authorization')?.match(/^Bearer ([A-Za-z0-9._~-]{20,8192})$/)?.[1];
      if(!token)return deny();
      await gateway.verify(token);
      await gateway.signOut(token);
      return reply(200,{status:'signed_out'});
    }
    const vault=await deviceVault(env.TALAWORKS_DEVICE_KEY,name,frontend);
    const startedAt=Date.now();
    let saved;
    if(action==='sign-in'){
      const login=await credentials.decrypt(body,'device-sign-in');
      issued=await gateway.signIn(login.email,login.password,true);
    }else{
      try{saved=await vault.open(request.headers.get('cookie')||'');}
      catch{setCookie('');return deny();}
      issued=await gateway.rotateBoundSession(saved,saved.refreshToken);
    }
    const {refreshToken,accessToken,user,session,principal,identities,expiresIn}=issued;
    const binding={principalId:user.id,sessionId:session.sessionId,identityId:session.activeIdentityId,issuer:session.providerIssuer};
    // Limit the returned access token to its remaining lifetime.
    const until=startedAt+expiresIn*1000;
    const remaining=Math.floor((until-Date.now())/1000);
    if(!refreshToken||!Number.isSafeInteger(until)||remaining<1||!activeNativeSession(issued)||!validDeviceBinding(binding)||
        (saved&&deviceFields.some(key=>saved[key]!==binding[key]))){
      throw Object.assign(new Error(),{status:401});
    }
    const sealed=await vault.seal({until,...binding,refreshToken});
    if(sealed.length>3700)throw Error();
    setCookie(sealed);
    return reply(200,{accessToken,user,session,principal,identities,expiresIn:remaining,renewalVersion:2});
  }catch(e){
    if(action==='refresh'||issued)setCookie('');
    // A provider may have rotated successfully even if the cookie could not be issued.
    if(issued?.accessToken)await gateway.signOut(issued.accessToken).catch(()=>{});
    if(e?.status===429)return deny(429,'TRY_AGAIN_LATER');
    if(e?.status===401||e?.status===403)return deny(401,action==='sign-in'?'SIGN_IN_FAILED':'SIGN_IN_REQUIRED');
    if(e?.status===400)return deny(400,'INVALID_CREDENTIAL_ENVELOPE');
    return deny(503,'SERVICE_UNAVAILABLE');
  }
}
