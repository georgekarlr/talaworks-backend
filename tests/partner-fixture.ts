import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {PGlite} from '@electric-sql/pglite';
import {createAccess} from '../src/bridge/access.ts';
import {createPartnerApi} from '../src/bridge/api.ts';
import {connectPartner,type Transport} from '../src/bridge/partner.ts';
import type {Registration,PublicKey,Role} from '../src/bridge/policy.ts';
import type {ResolveNative} from '../src/bridge/applications.ts';

export const base='https://bridge.invalid/bridge/v1';
export const keypair=()=>generateKeyPair('ES256');
export async function partnerFixture(resolve:ResolveNative){
  const db=new PGlite();
  await db.exec(await readFile(new URL('../src/bridge/schema.sql',import.meta.url),'utf8'));
  const state={time:Date.UTC(2027,0,1),consent:true,authAge:0,admit:true};
  const now=()=>state.time;
  const seconds=()=>Math.floor(now()/1000);
  const access=createAccess(db,base,async(_id,_op,principalId)=>({
    principalId,consented:state.consent,authenticatedAt:now()-state.authAge
  }),now);
  const api=createPartnerApi({db,access,resolve,admit:async()=>state.admit});
  const call=(path:string,method='GET',input?:unknown,token?:string)=>api(new Request(base+path,{
    method,headers:{'content-type':'application/json',...(token?{authorization:'Bearer '+token}:{})},
    body:input===undefined?undefined:JSON.stringify(input)
  }));
  async function register(scope:{organizationId:string;groupId:string},role:Role,permissions:string[],
      issuer='https://issuer.invalid/auth',provider?:Awaited<ReturnType<typeof keypair>>){
    const client=await keypair();
    const identity=provider??await keypair();
    const integrationId=randomUUID();
    const redirectUri='https://partner.invalid/signed-in';
    const c:Registration={...scope,role,issuer,tenant:'team',integrationId,redirectUri,audience:base,
      permissions,clientKey:await exportJWK(client.publicKey) as PublicKey,
      issuerKey:await exportJWK(identity.publicKey) as PublicKey,
      ...(permissions.includes('events')?{webhook:'https://partner.invalid/events'}:{})};
    await access.admin.register(c);
    const proof=async(sub:string,extra:Record<string,unknown>={},typ='talabridge-handoff+jwt',key=identity.privateKey)=>{
      const nonce=randomUUID();
      const handoff=await new SignJWT({iss:issuer,sub,aud:base,jti:nonce,iat:seconds(),exp:seconds()+60,
        email:'shared@example.invalid',tenant:c.tenant,integrationId,redirectUri,role,...scope,...extra})
        .setProtectedHeader({typ,alg:'ES256'}).sign(key);
      return {nonce,handoff};
    };
    const assertion=async(nonce:string,extra:Record<string,unknown>={},key=client.privateKey)=>
      new SignJWT({nonce,iss:integrationId,sub:integrationId,aud:base+'/exchange',jti:randomUUID(),
        iat:seconds(),exp:seconds()+60,...extra}).setProtectedHeader({typ:'talabridge-client+jwt',alg:'ES256'}).sign(key);
    async function exchange(sub:string,fields={},claims={}){
      const {handoff,nonce}=await proof(sub,fields);
      return {integrationId,redirectUri,handoff,clientAssertion:await assertion(nonce,claims)};
    }
    async function link(sub:string,principalId:string){
      const ticket=await proof(sub,{principalId},'talabridge-link+jwt');
      return access.admin.link(integrationId,principalId,ticket.handoff);
    }
    const grant=(id:string,names=permissions,expiry=now()+3600000)=>access.admin.grant(integrationId,id,names,expiry);
    const connect=async(sub:string,send:Transport=api)=>connectPartner({base,integrationId,redirectUri,
      now,send,signingKey:client.privateKey,...await proof(sub)});
    return {c,client,identity,proof,assertion,exchange,link,grant,connect};
  }
  return {api,db,access,state,register,now,seconds,call};
}
