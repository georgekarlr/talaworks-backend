import {SignJWT,jwtVerify} from 'jose';
import type {Access} from './access.ts';
import {openCase,type ResolveNative} from './applications.ts';
import {allows,deny,object,one,uuid,type Database,type Query} from './policy.ts';
import type {Transport} from './partner.ts';

type Row={id:string;sequence:string;grant_id:string;application:string;action:string;revision:string;attempts:number};
const maxAttempts=5;
const typ='talabridge-event+jwt';

// Claim one event at a time, with an expiring lease for a worker that crashes.
export async function deliverNext({db,access,resolve,signingKey,send}:{
  db:Database;access:Access;resolve:ResolveNative;signingKey:CryptoKey;send:Transport
}){
  const now=access.now();
  const row=await one<Row>(db,`UPDATE talabridge.events SET attempts=attempts+1,next_at=$1+30000
    WHERE id=(SELECT id FROM talabridge.events WHERE status='queued' AND next_at<=$1
      ORDER BY sequence LIMIT 1 FOR UPDATE SKIP LOCKED) RETURNING *`,[now]);
  if(!row)return 'idle';
  async function finish(status:'sent'|'failed'|'denied'|'queued'){
    await db.query(`UPDATE talabridge.events SET status=$1,next_at=$2
      WHERE id=$3 AND attempts=$4`,[status,access.now()+1000*2**row.attempts,row.id,row.attempts]);
    return status;
  }
  if(row.attempts>maxAttempts)return finish('failed');
  try{
    const d=await access.current(row.grant_id);
    if(!d||!allows(d,'events')||!allows(d,row.action)||!d.registration.webhook)return finish('denied');
    const {integrationId,webhook}=d.registration;
    const signal=AbortSignal.timeout(10000);
    await openCase(d,row.application,resolve,signal);
    const timestamp=Math.floor(access.now()/1000);
    const token=await new SignJWT({version:1,integrationId,application:row.application,action:row.action,
      revision:Number(row.revision),sequence:Number(row.sequence)}).setProtectedHeader({alg:'ES256',typ})
      .setJti(row.id).setIssuedAt(timestamp).setExpirationTime(timestamp+60).setAudience(webhook)
      .setIssuer(access.base).sign(signingKey);
    const current=await access.current(row.grant_id);
    if(!current||!allows(current,'events')||!allows(current,row.action)||current.registration.webhook!==webhook)
      return finish('denied');
    signal.throwIfAborted();
    const result=await send(new Request(webhook,{method:'POST',redirect:'manual',credentials:'omit',signal,
      headers:{'content-type':'application/jwt'},body:token}));
    if(result.ok&&!result.redirected)return finish('sent');
  }catch(e){
    if(object(e)&&e.code==='denied')return finish('denied');
  }
  return finish(row.attempts>=maxAttempts?'failed':'queued');
}

// Partner-side inbox. Commit the cursor and the local refresh job together.
// The callback is a hint to read authorized state, never a business command.
export async function receiveEvent(db:Database,token:string,options:{
  base:string;webhook:string;integrationId:string;key:CryptoKey;now?:()=>number;
  enqueue:(tx:Query,application:string)=>Promise<void>
}){
  const {base,webhook,integrationId,key,enqueue}=options;
  const now=Math.floor((options.now??Date.now)()/1000);
  if(token.length>8192)deny();
  const result=await jwtVerify(token,key,{algorithms:['ES256'],typ,issuer:base,audience:webhook,
    currentDate:new Date(now*1000),requiredClaims:['iat','exp','jti']}).catch(()=>deny());
  const p=result.payload;
  if(result.protectedHeader.typ!==typ||p.aud!==webhook||p.version!==1||p.integrationId!==integrationId||
    !uuid(p.jti)||!uuid(p.application)||!Number.isSafeInteger(p.iat)||!Number.isSafeInteger(p.exp)||
    p.iat!>now||p.exp!-p.iat!>60||!Number.isSafeInteger(p.sequence)||Number(p.sequence)<1||
    !Number.isSafeInteger(p.revision)||Number(p.revision)<1)deny();
  const application=p.application;
  return db.transaction(async tx=>{
    const fresh=await one(tx,`INSERT INTO talabridge.inbox AS i(client,application,sequence,revision,event)
      VALUES($1,$2,$3,$4,$5) ON CONFLICT (client,application) DO UPDATE
      SET sequence=excluded.sequence,revision=excluded.revision,event=excluded.event
      WHERE i.sequence<excluded.sequence AND i.revision<=excluded.revision AND i.event<>excluded.event
      RETURNING application`,[integrationId,application,p.sequence,p.revision,p.jti]);
    if(!fresh)return 'ignored';
    await enqueue(tx,application);
    return 'queued';
  });
}
