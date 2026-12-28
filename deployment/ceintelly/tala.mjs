import {lifecycle,scanLifecycle} from './lifecycle.mjs';
import {billingTeam} from './team.mjs';
import {organizationCart} from './cart.mjs';
import {renewal} from './renewal.mjs';
import {profileFor} from './profile.mjs';
import {deliver,local} from './activation.mjs';
// The existing TalaWorks API resolves the owner and quote locally.
const origin='https://talaworks.ceintelly.com';
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const hash=async data=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',
  new TextEncoder().encode(JSON.stringify(data)))),b=>b.toString(16).padStart(2,'0')).join('');
class Limited extends Error {}
const failure=(error,status=409)=>error instanceof Limited?response({state:'limited'},429):response({state:status===409?'refresh':'unavailable'},status);
const response=(body,status=200)=>Response.json(body,{status,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
export default {
  async scheduled(controller,env){
    await deliver(env);
    if(new Date(controller.scheduledTime).getUTCMinutes()%10===1)
      await scanLifecycle(env);
  },
  async fetch(req,env){
    try{
      if(req.url===origin+'/ceintelly-qrph'&&req.method==='GET'){
        const available=await env.ORDERS.enabled()||env.DRAIN==='yes';
        return response({available:available&&(await local(env,{action:'probe'})).ready===true});
      }
      if(req.url!==origin+'/ceintelly-qrph'||req.method!=='POST'||req.headers.get('origin')!==origin||
        !req.headers.get('content-type')?.startsWith('application/json')||Number(req.headers.get('content-length'))>1604096)
        return response({},403);
      const authorization=req.headers.get('authorization');
      if(!/^Bearer [^\s]+$/.test(authorization||''))return response({},401);
      const raw=await req.text();
      const bytes=new TextEncoder().encode(raw).length;
      if(bytes>1604096)return response({},413);
      const payload=JSON.parse(raw);
      const {action,org,revision,version,amount,profile,billingRevision}=payload;
      if(bytes>4096&&(action!=='lifecycle'||payload.op!=='cwt'||!payload.upload))return response({},413);
      const isTerm=['cart','terms','previewTerm','buyTerm','resumeTerm'].includes(action);
      if(action==='terms'&&'orderId' in payload&&(typeof payload.orderId!=='string'||!uuid.test(payload.orderId)))
        return response({},400);
      const isProfile=action==='billingRead'||action==='billingSave';
      if(!uuid.test(org)||(!isProfile&&!isTerm&&!['status','open','admin','team','lifecycle'].includes(action)))return response({},400);
      const billing=env.BILLING_PROFILES==='yes';
      if(isProfile&&!billing)return response({enabled:false});
      const enabled=action!=='team'&&action!=='lifecycle'&&!isProfile&&await env.ORDERS.enabled();
      if(action!=='team'&&action!=='lifecycle'&&!isProfile&&!enabled&&env.DRAIN!=='yes')return response({state:'off'});
      // The existing in-process API applies per-client limits to organization reads.
      // Preserve Cloudflare's ingress address only for those same-Worker requests.
      const ip=req.headers.get('cf-connecting-ip');
      if(!ip||ip.length>45||!/^[0-9a-fA-F:.]+$/.test(ip))return response({state:'unavailable'},503);
      const api=async(path,body)=>{
        const res=await env.API.fetch(new Request('https://talaworks-api.ceintelly.com/api/v1'+path,{
          method:body?'POST':'GET',headers:{origin,authorization,'cf-connecting-ip':ip,'x-talaworks-contract':'2026-11-30.v1',
            ...(body?{'content-type':'application/json'}:{})},
          body:body?JSON.stringify(body):undefined,redirect:'manual',signal:AbortSignal.timeout(9000)}));
        if(res.status===429)throw new Limited();
        if(res.redirected||!res.ok)throw Object.assign(Error('owner verification failed'),{status:res.status});
        return res.json();
      };
      const scope=await hash(['tw-annual-v1',org]);
      if(action==='lifecycle'){
        try{return response(await lifecycle(env,api,JSON.parse(raw)))}
        catch(error){return failure(error)}
      }
      if(action==='team'){
        try{return response(await billingTeam(env,api,payload,scope,hash))}
        catch(error){
          if(payload.op!=='alerts')return failure(error);
          if(error instanceof Limited||error?.status===429)return response({state:'limited'},429);
          if([401,403].includes(error?.status))return response({state:'denied'},error.status);
          return response({state:'unavailable'},503);
        }
      }
      if(action==='admin'){
        const result=await api('/subscription-admin',{action:'list',search:org});
        const target=result.organizations?.find(o=>o.organizationId===org);
        if(!target)return response({},403);
        const current=await env.ORDERS.status(scope,org,null);
        if(!current)return response({state:'none'});
        const packageData=JSON.parse(current.package);
        const plan=Array.isArray(packageData)?packageData:undefined;
        return response({state:current.state,id:current.id,amount:current.amount,plan});
      }
      const path='/organizations/'+org;
      const {organization:o,permissions}=await api(path);
      if(o?.organizationId!==org||!uuid.test(o.ownerPrincipalId)||o.status!=='active'||permissions?.isActiveOwner!==true)
        return response({},403);
      if(isProfile){
        const r=await profileFor(env,o,action==='billingSave'?'save':'read',profile);
        if(r.status!==200)return response({},r.status);
        return response({enabled:true,org,profile:r.profile});
      }
      const current=await env.ORDERS.status(scope,org,o.ownerPrincipalId);
      if(isTerm){
        if(!enabled&&action!=='terms')return response({state:'off'});
        if(action==='cart'){
          if(!billing)return response({state:'off'},409);
          try{return response(await organizationCart(env,o,scope,JSON.parse(raw),current,hash));}
          catch{return response({state:'conflict'},409)}
        }
        const result=await renewal(env,o,scope,JSON.parse(raw),current,hash);
        // One authenticated organization read covers the terms and initial owner cart.
        const settled=!result?.observation||['acknowledged','cancelled'].includes(result.observation.state);
        if(action==='terms'&&enabled&&billing&&!current&&settled&&result?.units){
          try{
            const initialCart=await organizationCart(env,o,scope,{op:'read'},null,hash);
            return response({...result,initialCart});
          }catch{/* The regular cart read remains available. */}
        }
        return response(result,result.state==='conflict'?409:200);
      }
      if(current&&current.state!=='ready')return response({state:current.state,id:current.id,amount:current.amount});
      if(!current&&o.subscription?.access==='active') {
        const history=await api(path+'/annual-payment');
        if(history.organizationId===org&&history.receipts?.some(r=>Date.parse(r.endsAt)>Date.now()))
          return response({state:'applied'});
      }
      if(!enabled||!['unsubscribed','expired'].includes(o.subscription?.access))return response({state:'off'});
      const [review,status]=await Promise.all([api(path+'/annual-review'),api(path+'/annual-payment')]);
      if(status.organizationId!==org||status.currency!=='PHP'||status.pending!==null||status.paymentReview||
         review.organizationId!==org||review.currency!=='PHP'||review.months!==12||!review.savedAt||
         !review.prices||review.savedVersion!==review.version||review.revision!==revision||
         review.version!==version||review.annualMinor!==amount||!Number.isSafeInteger(amount)||amount<100)
        return response({state:'conflict'},409);
      const plan=[review.staffSeats,review.additionalDatabaseGb,review.managedStorageTb];
      const rates=review.prices;
      if(!plan.every(v=>Number.isSafeInteger(v)&&v>=0)||
         rates.base+plan[0]*rates.staff+plan[1]*rates.database+plan[2]*rates.files!==amount)
        return response({state:'conflict'},409);
      const ref=await hash([scope,o.ownerPrincipalId,revision,version,plan,amount,review.savedAt,o.subscription.expiresAt]);
      if(current&&(current.ref!==ref||current.expires<=Date.now()/1000))return response({state:'review',id:current.id});
      if(action==='status')return response({state:current?'ready':'available'});
      // A repeated saved quote has one key even if a broken retry changes its price or seats.
      const identity={account_id:o.ownerPrincipalId,organization_id:org,
        idempotency_key:await hash(['tw-order-v2',org,o.ownerPrincipalId,revision,review.savedAt,o.subscription.expiresAt])};
      const saved=billing?await profileFor(env,o,'read'):null;
      if((saved&&saved.status!==200)||(billingRevision!==undefined&&
         (!saved?.profile||billingRevision!==saved.profile.revision)))return response({state:'conflict'},409);
      const order=saved?.profile?
        await env.ORDERS.openWithBilling(ref,scope,amount,plan,identity,
          {...saved.profile,organization:(o.displayName||'').slice(0,150)}):
        await env.ORDERS.open(ref,scope,amount,plan,identity);
      if(order.state!=='ready')return response({state:order.state,id:order.id});
      // Before revealing a payable QR, persist the exact package inside TalaWorks.
      const bound=await local(env,{action:'bind',...identity,revision,version,plan,amount,
        ref,id:order.id,intent:order.intent,expires:order.expires});
      if(bound.bound!==order.id)throw Error('Quote mismatch');
      return response({state:'ready',id:order.id,ticket:order.ticket,...(billingRevision!==undefined?{retained:order.retained===true}:{})});
    }catch(error){return failure(error,503);}
  }
};
