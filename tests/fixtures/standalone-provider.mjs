import {once} from 'node:events';
import {randomUUID, randomBytes, generateKeyPairSync} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {CompactEncrypt, importJWK} from 'jose';
import {createApp} from '../../src/http/app.ts';
import {nativeSession} from './native-session.ts';
import {rehearsalDb} from './rehearsal-db.mjs';
import {setupQueue} from './queue-access.mjs';

// Exercise the real HTTP gateway and caller-scoped SQL without remote requests.
// Only the identity provider, one-time challenges and notice source are synthetic.
export async function standaloneFixture(t,mailDeliveryConfigured=false) {
  const db=await rehearsalDb();
  t.after(()=>db.close());
  const q=await setupQueue(db);
  await q.actor(q.p1);
  const migration=readFileSync(new URL('../../docs/sql/20261228194439-scope-action-center.sql',import.meta.url),'utf8');
  const start=migration.indexOf('CREATE OR REPLACE FUNCTION public.tw_action_center_v1(');
  if(start<0)throw Error('Missing Action Center RPC');
  const sql=migration.slice(start);
  await db.exec(`begin;
    create table tw_identity.notice_settings_v1(viewer uuid primary key,workspace_muted jsonb not null default '{}',muted text[] not null default '{}');
    create table tw_identity.notice_reads_v1(viewer uuid,notice_id text,primary key(viewer,notice_id));
    create table tw_identity.notice_email_choices_v1(viewer uuid,topic text,primary key(viewer,topic));
    create table tw_identity.notice_email_start_v1(verified_at timestamptz);
    create function tw_identity.notice_staff_v1(uuid,uuid,text,text,boolean) returns jsonb language sql as $$select null::jsonb$$;
    create function tw_identity.applicant_label_v1(uuid) returns text language sql as $$select null::text$$;
    create function tw_identity.scoped_notice_feed_v1(a uuid,p_scope text,p_org uuid)
    returns table(key_id text,occurred timestamptz,audience text,category text,kind text,todo text,org uuid,grp uuid,sid uuid,group_name text,stage text,receipt_ref text,deadline timestamptz)
    language sql as $$
      select lpad(i::text,64,'0'),now(),case when i=1 then 'applicant' else 'staff' end,
       'messages','message',null::text,'${q.o}'::uuid,'${q.g}'::uuid,'${q.s}'::uuid,
       'Example','Review','example',null::timestamptz from generate_series(1,3) i
    $$;
    ${sql}
    commit;`);
  const origin='https://example.invalid', url='https://fixture.invalid';
  const email='operator@example.invalid', password=randomUUID();
  const sessionId=randomUUID(),identityId=randomUUID(),time='2026-01-01T00:00:00Z';
  const credentialConfig={
    privateKeyPem:generateKeyPairSync('rsa',{modulusLength:3072}).privateKey.export({format:'pem',type:'pkcs8'}).toString(),
    keyId:'fixture',challengeSecret:randomBytes(32).toString('hex')};
  let current,refresh,challenge;
  const state={writes:0,loginCalls:0,external:0,inactive:false,expired:false,logouts:0};
  const denied=()=>Response.json({}, {status:401});
  function issue(){
    current=randomUUID();refresh=randomUUID();
    return Response.json({access_token:current,refresh_token:refresh,expires_in:3600});
  }
  const provider=async(address,options)=>{
    if(!address.startsWith(url+'/')){state.external++;throw Error('No remote calls');}
    const path=address.slice(url.length);
    const token=new Headers(options.headers).get('authorization');
    const body=options.body?JSON.parse(options.body):{};
    if(path.startsWith('/rest/v1/rpc/tw_c2_') && path.endsWith('_challenge')){
      if(token||body.p_proof!==credentialConfig.challengeSecret||body.p_kid!=='fixture')return denied();
      if(path.endsWith('issue_challenge')){
        challenge=randomUUID();
        return Response.json({challenge,expiresAt:new Date(Date.now()+60000).toISOString()});
      }
      const valid=!!challenge&&body.p_id===challenge;
      if(valid)challenge=undefined;
      return Response.json(valid);
    }
    if(path==='/auth/v1/token?grant_type=password'){
      state.loginCalls++;
      return !token&&body.password===password&&body.email===email?issue():denied();
    }
    if(path==='/auth/v1/token?grant_type=refresh_token'){
      return !token&&refresh&&body.refresh_token===refresh?issue():denied();
    }
    if(!current||token!=='Bearer '+current)return denied();
    if(path==='/auth/v1/user')return Response.json({id:q.p1,email,email_confirmed_at:'2026-01-01'});
    if(path==='/auth/v1/logout?scope=local'){
      current=refresh=undefined;state.logouts++;
      return Response.json({});
    }
    if(path==='/rest/v1/rpc/tw_c2_session'){
      if(state.expired)return Response.json({code:'42501'},{status:403});
      const details=nativeSession(q.p1,sessionId);
      Object.assign(details.principal,{displayName:'Operator',primaryEmail:email,createdAt:time});
      Object.assign(details.session,{activeIdentityId:identityId,authenticatedAt:time,providerIssuer:url});
      Object.assign(details.identities[0],{identityId,issuer:url,subject:q.p1,displayLabel:'TalaWorks',verifiedAt:time});
      if(state.inactive)details.principal.accountState='disabled';
      return Response.json({...details,auditEntries:[]});
    }
    const input=body.p_input;
    try{
      if(path==='/rest/v1/rpc/tw_group_dashboard_v1'){
        if(input.action==='assign')state.writes++;
        const {rows}=await db.query('select tw_identity.group_dashboard_v1($1) as value',[JSON.stringify(input)]);
        return Response.json(rows[0].value);
      }
      if(path==='/rest/v1/rpc/tw_action_center_v1'){
        if(!['count','list'].includes(input.action))state.writes++;
        const {rows}=await db.query('select public.tw_action_center_v1($1) as value',[JSON.stringify(input)]);
        return Response.json(rows[0].value);
      }
    }catch(err){return Response.json({code:err.code},{status:err.code==='42501'?403:400});}
    throw Error('Unexpected route');
  };
  const app=createApp({url,publishableKey:'sb_publishable_fixture',allowedOrigin:origin,
    renewalEnabled:true,credentialConfig,groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,
    dataIntakeEnabled:true,dataProcessingEnabled:true,dashboardReadsEnabled:true,dashboardWritesEnabled:true,mailDeliveryConfigured},provider);
  app.listen(0,'127.0.0.1');
  await once(app,'listening');
  t.after(()=>{app.close();app.closeAllConnections()});
  const root='http://127.0.0.1:'+app.address().port+'/api/v1/';
  const send=async(path,payload,access,renew=false)=>{
    const r=await fetch(root+path,{method:payload?'POST':'GET',redirect:'error',signal:AbortSignal.timeout(10000),
      headers:{origin,'content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
        ...(renew?{'x-talaworks-session-renewal':'1'}:{}),...(access?{authorization:'Bearer '+access}:{})},
      body:payload?JSON.stringify(payload):undefined});
    if(r.headers.get('cache-control')!=='no-store')throw Error('Missing cache controls');
    return {status:r.status,data:await r.json()};
  };
  async function envelope(){
    const {data:c}=await send('auth/encryption-key');
    const key=await importJWK(c.publicKey,'RSA-OAEP-256');
    const input={audience:c.audience,challenge:c.challenge,purpose:'sign-in',email,password};
    const encryptedPayload=await new CompactEncrypt(new TextEncoder().encode(JSON.stringify(input)))
      .setProtectedHeader({alg:'RSA-OAEP-256',enc:'A256GCM',kid:c.publicKey.kid}).encrypt(key);
    return {version:1,encryptedPayload};
  }
  return {db,q,state,send,envelope,root,origin,email,password};
}
