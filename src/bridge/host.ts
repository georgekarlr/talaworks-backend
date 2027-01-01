import {bridgeFailure,createPartnerApi} from './api.ts';
import {createManagement,checkedProvider,type ManagementOptions,type ExternalPartner} from './management.ts';
import {deny,https,invalid,uuid} from './policy.ts';
import {linkReview,type LinkReview,type VerifiedSession} from './confirmation.ts';
import type {Transport} from './partner.ts';

export type BridgeOptions=Parameters<typeof createPartnerApi>[0]&{management?:Omit<ManagementOptions,'db'|'access'>};
const privateHeaders={'cache-control':'private, no-store','referrer-policy':'no-referrer','x-content-type-options':'nosniff'};
const hidden=()=>Response.json({error:'hidden'},{status:404,headers:privateHeaders});

// Dedicate a service to these routes. Never infer the public origin from forwarded headers.
export function createBridgeHost(options:BridgeOptions):Transport{
  const {access,db,management,admit}=options;
  const api=createPartnerApi(options);
  const admin=management&&createManagement({...management,access,db});
  const {origin}=https(access.base);
  return async request=>{
    try{
      const url=new URL(request.url);
      if(url.origin!==origin||url.search||url.hash||request.headers.has('cookie'))return hidden();
      if(request.url.startsWith(access.base+'/'))return await api(request);
      const match=url.pathname.match(/^\/api\/v1\/organizations\/([0-9a-f-]+)\/talabridge$/);
      if(!admin||!match||!uuid(match[1])||request.method!=='POST')return hidden();
      if(!await admit(request))return Response.json({error:'limited'},{status:429,headers:privateHeaders});
      return await admin(request,match[1]);
    }catch(error){return bridgeFailure(error);}
  };
}

type LoginOptions={
  partner:ExternalPartner;
  // Verify session binding, native reauthentication, consent and CSRF on the trusted portal.
  session:(request:Request,intent:'link'|'sign-in'|'callback')=>Promise<VerifiedSession>;
  // Store proof or exchange it on the server. The browser receives only a clean redirect.
  signedIn:(session:VerifiedSession,proof:{handoff:string;nonce:string})=>Promise<void>;
  // Store the review in the protected session. Never serialize it to a page.
  review?:{url:string;save:(session:VerifiedSession,review:LinkReview)=>Promise<void>};
  returnUrl:string
};

// Mount on the registered portal origin. Each profile owns one exact callback.
export function createLoginRoutes({partner,session,signedIn,review,returnUrl}:LoginOptions):Transport{
  const {redirectUri,integrationId}=partner.registration;
  const {origin}=https(redirectUri);
  for(const url of review?[review.url,returnUrl]:[returnUrl]){
    if(https(url).origin!==origin||url.includes('?')||url===redirectUri)invalid();
  }
  const start=origin+'/bridge/v1/onboarding/'+integrationId+'/';
  const redirect=(location:string)=>new Response(null,{status:303,headers:{...privateHeaders,location}});
  return async request=>{
    try{
      if(request.method==='POST'&&(request.url===start+'link'||request.url===start+'sign-in')){
        if(request.headers.get('origin')!==origin)deny();
        const link=request.url===start+'link';
        const state=await session(request,link?'link':'sign-in');
        if(link&&!uuid(state.principalId))deny();
        const provider=await checkedProvider(partner);
        return redirect(await provider.begin(state.binding,link?state.principalId:undefined));
      }
      if(request.method!=='GET'||request.url.split('?')[0]!==redirectUri)return hidden();
      const state=await session(request,'callback');
      const provider=await checkedProvider(partner);
      const proof=review?await provider.redeem(state.binding,request.url):await provider.finish(state.binding,request.url,true);
      if(proof.kind==='link'){
        if(!review)deny();
        await review.save(state,linkReview(state,provider.registration(),proof));
        return redirect(review.url);
      }
      if(proof.kind==='handoff')await signedIn(state,{handoff:proof.handoff,nonce:proof.nonce});
      return redirect(returnUrl);
    }catch(error){return bridgeFailure(error);}
  };
}
