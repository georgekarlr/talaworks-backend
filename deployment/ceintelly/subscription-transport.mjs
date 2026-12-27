import {WorkerEntrypoint} from 'cloudflare:workers';
import {connect} from 'cloudflare:sockets';
import {deliver,mailConfig,mailbox} from './mail.mjs';

const brands={
 talaworks:['TalaWorks','https://talaworks.ceintelly.com/app/settings?tab=billing'],
 studyverse:['StudyVerse','https://studyverse.ceintelly.com/membership']
};
const events={
 test:'Test notification',ending:'Upcoming expiry',expired:'Coverage expired',extended:'Coverage extended',
 activated:'Coverage active','coverage changed':'Coverage changed','seat allowance changed':'Seat allowance updated',
 'over capacity':'Storage limit exceeded','workspace paused':'Workspace access paused',restored:'Access or capacity restored',
 'still pending':'Storage or access review pending','payment review':'Payment confirmation pending'
};
const products={TW_ANNUAL:'Organization plan',CSV_ANNUAL:'Membership',TW_STORAGE:'File storage',CSV_STORAGE:'File storage',
 TW_DATABASE:'Database storage',CSV_DATABASE:'Database storage',TW_STAFF:'Staff seats',base:'Organization plan',files:'Files',db:'Database'};

export function message(app,job,from){
 if(!mailbox(job.to)||!mailbox(from)||!from.toLowerCase().endsWith('@ceintelly.com')||
   !Object.hasOwn(events,job.event)||!/^[0-9a-f-]{36}$/.test(job.id))return;
 const [brand,link]=brands[app],title=events[job.event];
 const label=products[job.product]||'Subscription';
 const when=job.effective?new Date(job.effective).toLocaleString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium',timeStyle:'short'})+' Manila':'';
 const body=[brand+' · '+title,'',job.event==='test'?'Your verified address can receive subscription reminders. This test does not change your preferences.':
  label+(Number.isInteger(job.quantity)?' × '+job.quantity:'')+' · '+when,
  job.event==='payment review'?'Check payment status before paying again.':'',
  'Sign in to review current dates, allowances and notification settings.',link,
  '','This is a subscription notice. No payment or invoice is attached.'].join('\r\n');
 return ['From: '+brand+' <'+from+'>','To: <'+job.to+'>','Subject: '+brand+' - '+title,
  'Date: '+new Date().toUTCString().replace('GMT','+0000'),'Message-ID: <'+job.id+'@ceintelly.com>',
  'MIME-Version: 1.0','Content-Type: text/plain; charset=UTF-8','Content-Transfer-Encoding: base64','',
  Buffer.from(body).toString('base64').match(/.{1,76}/g).join('\r\n'),'.'].join('\r\n');
}

const b64=value=>Buffer.from(value).toString('base64url');
function key(env,app){return JSON.parse(app==='talaworks'?env.TALA_NOTICE_KEY:env.STUDY_NOTICE_KEY)}
function publicKey(jwk){return b64(Buffer.concat([Buffer.from([4]),Buffer.from(jwk.x,'base64url'),Buffer.from(jwk.y,'base64url')]))}
export function endpoint(value){
 if(typeof value!=='string'||value.length>2048)return false;
 try{
  const url=new URL(value);
  if(url.protocol!=='https:'||url.port||url.username||url.password||url.hash||url.href!==value||url.pathname.length<12)return false;
  return (url.hostname==='fcm.googleapis.com'&&/^\/wp\/|^\/fcm\/send\//.test(url.pathname))||
   (url.hostname==='updates.push.services.mozilla.com'&&url.pathname.startsWith('/wpush/'))||
   url.hostname==='web.push.apple.com'||/^[a-z0-9-]+\.notify\.windows\.com$/.test(url.hostname);
 }catch{return false}
}
// Empty body by design. Device previews cannot reveal recipient or billing data.
async function push(jwk,destination){
 if(!endpoint(destination))return 'failed';
 const audience=new URL(destination).origin;
 const payload=b64(JSON.stringify({typ:'JWT',alg:'ES256'}))+'.'+b64(JSON.stringify({
  aud:audience,exp:Math.floor(Date.now()/1000)+3600,sub:'https://ceintelly.com'}));
 const signing=await crypto.subtle.importKey('jwk',jwk,{name:'ECDSA',namedCurve:'P-256'},false,['sign']);
 const signature=await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},signing,new TextEncoder().encode(payload));
 const result=await fetch(destination,{method:'POST',body:new Uint8Array(0),redirect:'manual',signal:AbortSignal.timeout(9000),
  headers:{TTL:'600',Urgency:'normal',Authorization:'vapid t='+payload+'.'+b64(signature)+', k='+publicKey(jwk)}});
 if(result.ok)return 'accepted';
 if([404,410].includes(result.status))return 'gone';
 return result.status===429||result.status>=500?'retry':'failed';
}

export function transport(env,app){
 return {
  capabilities(){
   const cfg=mailConfig(env);
   return {key:publicKey(key(env,app)),email:!!cfg&&cfg.from.toLowerCase().endsWith('@ceintelly.com')};
  },
  valid: value=>endpoint(value),
  async send(job){
   try{
    if(job.channel==='push')return await push(key(env,app),job.destination);
    const config=mailConfig(env);
    if(!config||job.channel!=='email'||!mailbox(job.destination))return 'failed';
    return await deliver(config,{...job,to:job.destination},connect,18000,(item,from)=>message(app,item,from));
   }catch{return 'uncertain'}
  }
 };
}

// Bound only to the StudyVerse Worker. No fetch endpoint or arbitrary message bodies.
export class StudyDelivery extends WorkerEntrypoint{
 capabilities(){return transport(this.env,'studyverse').capabilities()}
 valid(value){return endpoint(value)}
 send(job){return transport(this.env,'studyverse').send(job)}
}
