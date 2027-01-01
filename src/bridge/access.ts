import {importJWK,jwtVerify,type JWTPayload} from 'jose';
import {randomBytes,randomUUID} from 'node:crypto';
import {redeemBridgeHandoff,type VerifiedHandoff} from '../domain/bridge-handoff.ts';
import {canonical,conflict,deny,digest,exact,https,issuerUrl,invalid,label,one,permissions,unauthenticated,uuid,
  type Database,type Delegation,type PublicKey,type Query,type Registration} from './policy.ts';

type Identity=Pick<VerifiedHandoff,'issuer'|'tenant'|'subject'>;
type LinkConfirmation={principalId:string;authenticatedAt:number;consented:boolean;expiresAt?:number};
export type Exchange={integrationId:string;redirectUri:string;clientAssertion:string;handoff:string};
const key=async(k:PublicKey)=>{
  if(!exact(k,['kty','crv','x','y'])||k.kty!=='EC'||k.crv!=='P-256'||!label(k.x)||!label(k.y))invalid();
  return importJWK(k,'ES256');
};

async function verified(token:string,k:PublicKey,typ:string,issuer:string,audience:string,now:number){
  let p:JWTPayload;
  try{
    const result=await jwtVerify(token,await key(k),{algorithms:['ES256'],typ,issuer,audience,
      requiredClaims:['iat','exp','sub','jti'],currentDate:new Date(now)});
    if(result.protectedHeader.typ!==typ)unauthenticated();
    p=result.payload;
  }catch{return unauthenticated();}
  if(p.aud!==audience||!label(p.sub)||!uuid(p.jti)||!Number.isSafeInteger(p.iat)||!Number.isSafeInteger(p.exp)||
     p.iat!*1000>now||p.exp!<=p.iat!||p.exp!-p.iat!>60)unauthenticated();
  return p;
}

async function proofFor(c:Registration,token:string,typ:string,now:number,principal?:string):Promise<VerifiedHandoff>{
  const p=await verified(token,c.issuerKey,typ,c.issuer,c.audience,now);
  if(p.redirectUri!==c.redirectUri||p.tenant!==c.tenant||p.integrationId!==c.integrationId||
     p.organizationId!==c.organizationId||p.groupId!==c.groupId||p.role!==c.role||
     (principal!==undefined&&p.principalId!==principal))unauthenticated();
  return {issuer:c.issuer,tenant:c.tenant,subject:p.sub!,nonce:p.jti!,audience:c.audience,
    integrationId:c.integrationId,organizationId:c.organizationId,groupId:c.groupId,
    issuedAtMs:p.iat!*1000,expiresAtMs:p.exp!*1000};
}

async function consume(tx:Query,parts:string[],expiresAt:number,now:number){
  if(expiresAt<=now)unauthenticated();
  const row=await one(tx,`INSERT INTO talabridge.proofs VALUES($1,$2)
    ON CONFLICT DO NOTHING RETURNING digest`,[digest(JSON.stringify(parts)),expiresAt]);
  if(!row)unauthenticated();
}
const useProof=(tx:Query,p:VerifiedHandoff,now:number)=>
  consume(tx,['identity',p.issuer,p.tenant,p.nonce],p.expiresAtMs,now);

const live=`SELECT g.expires_at AS expiry, g.id AS "grantId", l.principal AS "principalId", c.registration, g.permissions
  FROM talabridge.grants g JOIN talabridge.clients c ON c.id=g.client
  JOIN talabridge.links l ON l.id=g.identity_id
  WHERE NOT c.revoked AND NOT l.revoked AND NOT g.revoked AND g.expires_at>$1
    AND c.registration->>'audience'=$2 AND c.registration->>'issuer'=l.issuer
    AND c.registration->>'tenant'=l.tenant`;
const maxSessionSeconds=300;

// Only a trusted administration process may receive the provisioning interface.
// Direct link and unlink are closed by default. A custom confirmNative must
// reauthenticate independently and collect consent for this exact operation.
export function createAccess(db:Database,base:string,confirmNative:(
  identity:Identity,operation:'link'|'unlink',principalId:string,client?:Readonly<Registration>
)=>Promise<LinkConfirmation> = async()=>deny(),clock:()=>number=Date.now){
  const origin=https(base);
  if(origin.pathname!=='/bridge/v1'||base.includes('?'))invalid();
  const now=()=>{const n=clock();if(!Number.isSafeInteger(n)||n<1)deny();return n;};
  async function client(id:string,tx:Query=db){
    if(!uuid(id))unauthenticated();
    const row=await one<{registration:Registration}>(tx,`SELECT registration FROM talabridge.clients
      WHERE id=$1 AND NOT revoked AND registration->>'audience'=$2 FOR SHARE`,[id,base]);
    if(!row)unauthenticated();
    return row.registration;
  }
  async function confirm({issuer,tenant,subject,expiresAtMs}:Identity&{expiresAtMs?:number},
      op:'link'|'unlink',id:string,registration?:Registration){
    const {principalId,consented,authenticatedAt,expiresAt}=await confirmNative({issuer,tenant,subject},op,id,registration);
    if(!uuid(id)||principalId!==id||consented!==true||!Number.isSafeInteger(authenticatedAt)||
       expiresAt!==undefined&&!Number.isSafeInteger(expiresAt))deny();
    // Recheck after any database lock waits, before committing the audit and change.
    const check=()=>{
      const at=now();
      if(expiresAtMs!==undefined&&expiresAtMs<=at)unauthenticated();
      if(at<authenticatedAt||at-authenticatedAt>60000||expiresAt!==undefined&&expiresAt<=at)deny();
    };
    check();
    return check;
  }
  async function audit(tx:Query,action:'link'|'enroll'|'unlink',actor:string,identityId:string,clientId?:string){
    await tx.query(`INSERT INTO talabridge.identity_log(action,actor,identity_id,client,occurred_at)
      VALUES($1,$2,$3,$4,$5)`,[action,actor,identityId,clientId??null,now()]);
  }
  const admin={
    async register(input:Registration,tx:Query=db){
      const c=structuredClone(input);
      if(!exact(c,['issuer','tenant','audience','integrationId','organizationId','groupId','role',
        'redirectUri','clientKey','issuerKey','permissions',...(c.webhook?['webhook']:[])])||
        ![c.integrationId,c.organizationId,c.groupId].every(uuid)||!label(c.tenant)||
        c.audience!==base||!['applicant','staff'].includes(c.role))invalid();
      issuerUrl(c.issuer);https(c.redirectUri);
      permissions(c.role,c.permissions);
      if(c.webhook)https(c.webhook);
      if(c.permissions.includes('events')!==!!c.webhook)invalid();
      await key(c.clientKey);await key(c.issuerKey);
      if(c.clientKey.x===c.issuerKey.x&&c.clientKey.y===c.issuerKey.y)invalid();
      const added=await one(tx,'INSERT INTO talabridge.clients(id,registration) VALUES($1,$2) ON CONFLICT DO NOTHING RETURNING id',[c.integrationId,JSON.stringify(c)]);
      if(!added)conflict();
    },
    async link(integrationId:string,principalId:string,token:string,requestGrant=false){
      const c=await client(integrationId);
      const p=await proofFor(c,token,'talabridge-link+jwt',now(),principalId);
      const check=await confirm(p,'link',principalId,c);
      return db.transaction(async tx=>{
        if(canonical(await client(integrationId,tx))!==canonical(c))deny();
        await useProof(tx,p,now());
        const added=await one<{id:string}>(tx,`INSERT INTO talabridge.links(id,issuer,tenant,subject,principal,linked_at)
          VALUES($1,$2,$3,$4,$5,$6) ON CONFLICT DO NOTHING RETURNING id`,[randomUUID(),p.issuer,p.tenant,p.subject,principalId,now()]);
        if(added)await audit(tx,'link',principalId,added.id,integrationId);
        if(!requestGrant){
          check();
          return added?.id??deny();
        }
        // Reuse only the same independently confirmed principal. Each client needs its own consent.
        const identity=added??await one<{id:string}>(tx,`SELECT id FROM talabridge.links WHERE issuer=$1 AND tenant=$2
          AND subject=$3 AND principal=$4 AND NOT revoked FOR UPDATE`,[p.issuer,p.tenant,p.subject,principalId]);
        if(!identity)deny();
        const pending=await one(tx,`INSERT INTO talabridge.enrollments(client,identity_id,requested_at) VALUES($1,$2,$3)
          ON CONFLICT (client,identity_id) DO UPDATE SET id=gen_random_uuid(),requested_at=excluded.requested_at,grant_id=NULL
          WHERE NOT EXISTS (SELECT 1 FROM talabridge.grants g WHERE g.client=$1 AND g.identity_id=$2
            AND NOT g.revoked AND g.expires_at>$3) RETURNING id`,[integrationId,identity.id,now()]);
        if(!pending)conflict();
        await audit(tx,'enroll',principalId,identity.id,integrationId);
        check();
        return identity.id;
      });
    },
    async unlink(id:string){
      if(!uuid(id))deny();
      const entry=await one<Identity&{principal:string}>(db,`SELECT issuer,tenant,subject,principal
        FROM talabridge.links WHERE id=$1 AND NOT revoked`,[id]);
      if(!entry)deny();
      const check=await confirm(entry,'unlink',entry.principal);
      await db.transaction(async tx=>{
        const changed=await one(tx,`UPDATE talabridge.links SET revoked=true
          WHERE id=$1 AND principal=$2 AND issuer=$3 AND tenant=$4 AND subject=$5 AND NOT revoked RETURNING id`,
          [id,entry.principal,entry.issuer,entry.tenant,entry.subject]);
        if(!changed)deny();
        await tx.query('UPDATE talabridge.grants SET revoked=true WHERE identity_id=$1 AND NOT revoked',[id]);
        await audit(tx,'unlink',entry.principal,id);
        check();
      });
    },
    async grant(integrationId:string,identityId:string,names:string[],expiresAt:number,tx:Query=db){
      const granted=[...names];
      const c=await client(integrationId,tx);
      permissions(c.role,granted);
      if(!granted.every(n=>c.permissions.includes(n))||!Number.isSafeInteger(expiresAt)||expiresAt<=now())deny();
      const id=randomUUID();
      const row=await one(tx,`INSERT INTO talabridge.grants(id,client,identity_id,permissions,expires_at)
        SELECT $1,$2,id,$3,$4 FROM talabridge.links WHERE id=$5 AND NOT revoked AND issuer=$6 AND tenant=$7 FOR SHARE
        RETURNING id`,[id,c.integrationId,granted,expiresAt,identityId,c.issuer,c.tenant]);
      if(!row)deny();
      return id;
    },
    async revokeGrant(id:string){await db.query('UPDATE talabridge.grants SET revoked=true WHERE id=$1',[id]);},
    async revokeClient(id:string){await db.query('UPDATE talabridge.clients SET revoked=true WHERE id=$1',[id]);},
    async prune(){
      await db.query('DELETE FROM talabridge.oidc_flows WHERE expires_at<=$1',[now()]);
      await db.query('DELETE FROM talabridge.proofs WHERE expires_at<=$1',[now()]);
      await db.query('DELETE FROM talabridge.sessions WHERE expires_at<=$1',[now()]);
    }
  };
  async function exchange(input:Exchange){
    if(!exact(input,['integrationId','redirectUri','clientAssertion','handoff']))invalid();
    const {integrationId,redirectUri,clientAssertion,handoff}=input;
    const c=await client(integrationId);
    if(redirectUri!==c.redirectUri)unauthenticated();
    const a=await verified(clientAssertion,c.clientKey,'talabridge-client+jwt',integrationId,base+'/exchange',now());
    if(a.sub!==integrationId||!uuid(a.nonce))unauthenticated();
    const accessToken=randomBytes(32).toString('base64url');
    const {issuer,tenant,audience,organizationId,groupId}=c;
    let until=0;
    const result=await redeemBridgeHandoff(handoff,{issuer,tenant,audience,integrationId,organizationId,groupId},{
      now,verify:async ticket=>proofFor(c,ticket,'talabridge-handoff+jwt',now()),
      consumeOnce:async p=>db.transaction(async tx=>{
        if(p.nonce!==a.nonce)unauthenticated();
        const d=await one<Delegation&{expiry:string}>(tx,live+
          ' AND c.id=$3 AND l.subject=$4 FOR SHARE',[now(),base,integrationId,p.subject]);
        if(!d)unauthenticated();
        await consume(tx,['client',integrationId,a.jti!],a.exp!*1000,now());
        await useProof(tx,p,now());
        const issued=now();
        until=Math.min(Number(d.expiry),issued+maxSessionSeconds*1000);
        if(until<=issued||p.expiresAtMs<=issued||a.exp!*1000<=issued)unauthenticated();
        await tx.query('INSERT INTO talabridge.sessions VALUES($1,$2,$3)',[digest(accessToken),d.grantId,until]);
        return {principalId:d.principalId,organizationId,groupId};
      })
    });
    if(!result)unauthenticated();
    return {accessToken,tokenType:'Bearer',expiresIn:Math.max(0,Math.floor((until-now())/1000))};
  }
  async function resolve(token:string){
    if(!/^[A-Za-z0-9_-]{43}$/.test(token))unauthenticated();
    const active=await one<Delegation>(db,live+` AND g.id=(SELECT grant_id FROM talabridge.sessions
      WHERE digest=$3 AND expires_at>$1)`,[now(),base,digest(token)]);
    if(!active)unauthenticated();
    return active;
  }
  const current=(id:string)=>one<Delegation>(db,live+' AND g.id=$3',[now(),base,id]);
  const logout=async(token:string)=>{await db.query('DELETE FROM talabridge.sessions WHERE digest=$1',[digest(token)]);};
  return {admin,base,exchange,resolve,current,logout,now};
}
export type Access=ReturnType<typeof createAccess>;
