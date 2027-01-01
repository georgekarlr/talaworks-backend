import type {Access} from './access.ts';
import {readBridgeBody,bridgeFailure} from './api.ts';
import {canonical,conflict,deny,digest,exact,https,invalid,label,object,one,permissions,unauthenticated,uuid,
  type Database,type Registration} from './policy.ts';
import type {Transport} from './partner.ts';
import {openProvider,providerRegistration,type ProviderOptions} from './provider.ts';

export const nativeVersion='2026-11-30.v1';
type Provider=Awaited<ReturnType<typeof openProvider>>;
type Registrar=Pick<Provider,'registration'|'register'>;
export type ApprovedPartner<T extends Registrar=Registrar>={
  name:string;groupName:string;registration:Registration;
  // Discovery is deliberately lazy. An issuer outage must never prevent revocation.
  open:()=>Promise<T>
};
export type ExternalPartner=ApprovedPartner<Provider>;
export async function approvedPartner(name:string,groupName:string,config:ProviderOptions):Promise<ExternalPartner>{
  return {name,groupName,registration:await providerRegistration(config),open:()=>openProvider(config)};
}

export type ManagementOptions={
  db:Database;access:Access;partners:ApprovedPartner[];
  owner:(authorization:string,organizationId:string,signal:AbortSignal)=>Promise<string>;
  person:(principal:string,client:Registration)=>Promise<{name:string;eligible:boolean}>;
};
const headers={'cache-control':'private, no-store','x-content-type-options':'nosniff','referrer-policy':'no-referrer'};
const minute=60000;
type Enrollment={id:string;identity_id:string;principal:string;grant_id:string|null;expires_at:string|null;
  permissions:string[]|null;revoked:boolean|null;requested_at:string};
const members=`SELECT e.id,e.identity_id,e.requested_at,e.grant_id,l.principal,g.permissions,g.expires_at,g.revoked
  FROM talabridge.enrollments e JOIN talabridge.links l ON e.identity_id=l.id
  LEFT JOIN talabridge.grants g ON e.grant_id=g.id AND e.client=g.client AND e.identity_id=g.identity_id
  WHERE e.client=$1 AND NOT l.revoked`;
const revision=(p:ApprovedPartner)=>digest(canonical([p.name,p.groupName,p.registration]));
export async function checkedProvider<T extends Registrar>(partner:ApprovedPartner<T>){
  const provider=await partner.open();
  if(canonical(provider.registration())!==canonical(partner.registration))conflict();
  return provider;
}

// A fixed native origin or private service binding resolves the active owner.
// A partner token, user-supplied role or organization name never proves ownership.
export function nativeOwner(origin:string,send:Transport=fetch){
  if(https(origin+'/').origin!==origin)invalid();
  return async(authorization:string,org:string,signal:AbortSignal)=>{
    if(!uuid(org))invalid();
    const response=await send(new Request(origin+'/api/v1/organizations/'+org,{signal,redirect:'manual',
      headers:{authorization,'x-talaworks-contract':nativeVersion},credentials:'omit',cache:'no-store'}));
    if(!response.ok||response.redirected)deny();
    const result:unknown=await response.json();
    if(!object(result)||!object(result.permissions)||result.permissions.isActiveOwner!==true||
      !object(result.organization)||result.organization.status!=='active'||result.organization.organizationId!==org||
      !uuid(result.organization.ownerPrincipalId))deny();
    return result.organization.ownerPrincipalId;
  };
}

export function createManagement(options:ManagementOptions){
  const {db,access,partners,owner,person}=options;
  const ids=new Set<string>();
  for(const {registration:r,name,groupName} of partners){
    if(!label(name)||!label(groupName)||!uuid(r.integrationId)||!uuid(r.organizationId)||!uuid(r.groupId)||
       ids.has(r.integrationId)||access.base!==r.audience)invalid();
    ids.add(r.integrationId);
  }
  async function describe(p:ApprovedPartner){
    const r=p.registration;
    const stored=await one<{revoked:boolean;matches:boolean}>(db,
      'SELECT revoked, registration=$2::jsonb AS matches FROM talabridge.clients WHERE id=$1',
      [r.integrationId,JSON.stringify(r)]);
    if(stored&&!stored.matches)conflict();
    const state=!stored?'available':stored.revoked?'revoked':'registered';
    const roster=[];
    if(state==='registered'){
      const rows=await db.query<Enrollment>(members+' ORDER BY e.requested_at DESC,e.id',[r.integrationId]);
      for(const row of rows.rows){
        const {name,eligible}=await person(row.principal,r);
        if(!label(name))deny();
        const expiresAt=row.expires_at===null?null:Number(row.expires_at);
        const status=row.revoked?'revoked':expiresAt!==null?expiresAt<=access.now()?'expired':'active':
          Number(row.requested_at)+1440*minute<=access.now()?'expired':'pending';
        roster.push({id:row.id,name,eligible,status,grantId:row.grant_id,permissions:row.permissions??[],expiresAt});
      }
    }
    return {id:r.integrationId,name:p.name,groupId:r.groupId,groupName:p.groupName,role:r.role,
      issuer:r.issuer,tenant:r.tenant,redirectUri:r.redirectUri,webhook:r.webhook??null,
      allowed:r.permissions,state,revision:revision(p),roster};
  }
  async function mutate(p:ApprovedPartner,input:Record<string,unknown>,actor:string,verify:()=>Promise<void>){
    const r=p.registration,id=r.integrationId,action=input.action;
    const common=['action','expectedActor','client','revision','confirm'];
    if(input.confirm!==true||input.revision!==revision(p))conflict();
    const edit=action==='grant'||action==='replace';
    const extra=action==='grant'?['enrollment','permissions','minutes']:action==='replace'?
      ['enrollment','permissions','grantId']:action==='revoke_grant'?['enrollment','grantId']:[];
    if(!exact(input,[...common,...extra])||
      !edit&&action!=='register'&&action!=='revoke_client'&&action!=='revoke_grant')invalid();
    if(edit){
      if(!Array.isArray(input.permissions))invalid();
      permissions(r.role,input.permissions);
      if(!input.permissions.every(n=>r.permissions.includes(n)))deny();
    }
    const registration=action==='register'?await checkedProvider(p):null;
    await verify();
    await db.transaction(async tx=>{
      const audit=async(grantId?:string,until?:number)=>tx.query(`INSERT INTO talabridge.management_log
        (client,actor,occurred_at,action,grant_id,permissions,expires_at) VALUES($1,$2,$3,$4,$5,$6,$7)`,
        [id,actor,access.now(),action,grantId??null,input.permissions??null,until??null]);
      if(registration){
        await registration.register(tx);
        await audit();return;
      }
      if(!await one(tx,`SELECT id FROM talabridge.clients WHERE id=$1 AND registration=$2::jsonb AND NOT revoked FOR UPDATE`,
        [id,JSON.stringify(r)]))conflict();
      if(action==='revoke_client'){
        await tx.query('UPDATE talabridge.clients SET revoked=true WHERE id=$1',[id]);
        await tx.query('UPDATE talabridge.grants SET revoked=true WHERE client=$1 AND NOT revoked',[id]);
        await audit();return;
      }
      if(!uuid(input.enrollment))invalid();
      const row=await one<Enrollment>(tx,members+' AND e.id=$2 FOR UPDATE OF e,l',[id,input.enrollment]);
      if(!row)deny();
      if(action!=='grant'){
        if(!uuid(input.grantId)||row.grant_id!==input.grantId||row.revoked)conflict();
        if(!await one(tx,'UPDATE talabridge.grants SET revoked=true WHERE client=$1 AND id=$2 AND NOT revoked RETURNING id',
          [id,row.grant_id]))conflict();
        if(action==='revoke_grant'){await audit(input.grantId);return;}
      }else{
        if(row.grant_id||Number(row.requested_at)+1440*minute<=access.now())conflict();
        if(![60,1440,10080,43200].includes(Number(input.minutes))||typeof input.minutes!=='number')invalid();
        await tx.query('UPDATE talabridge.grants SET revoked=true WHERE client=$1 AND identity_id=$2 AND expires_at<=$3',
          [id,row.identity_id,access.now()]);
      }
      if((await person(row.principal,r)).eligible!==true)deny();
      const until=action==='grant'?access.now()+Number(input.minutes)*minute:Number(row.expires_at);
      if(until<=access.now())conflict();
      const grant=await access.admin.grant(id,row.identity_id,input.permissions as string[],until,tx);
      await tx.query('UPDATE talabridge.enrollments SET grant_id=$2 WHERE id=$1',[row.id,grant]);
      await audit(grant,until);
    });
  }
  return async(request:Request,org:string):Promise<Response>=>{
    try{
      if(request.method!=='POST'||!uuid(org)||request.headers.get('x-talaworks-contract')!==nativeVersion)invalid();
      const authorization=request.headers.get('authorization');
      if(!authorization||!/^Bearer [^\s,]+$/.test(authorization))unauthenticated();
      const input=await readBridgeBody(request);
      if(!object(input)||!uuid(input.expectedActor))invalid();
      const actor=input.expectedActor;
      const verify=async()=>{if(await owner(authorization,org,request.signal)!==actor)deny();};
      await verify();
      const choices=partners.filter(p=>p.registration.organizationId===org);
      if(input.action==='list'){
        if(!exact(input,['action','expectedActor']))invalid();
      }else{
        const p=choices.find(p=>p.registration.integrationId===input.client);
        if(!p)deny();
        await mutate(p,input,actor,verify);
      }
      const clients=[];
      for(const p of choices)clients.push(await describe(p));
      await verify();
      return Response.json({organizationId:org,actor,clients},{headers});
    }catch(e){return bridgeFailure(e);}
  };
}
