// Local operator-only verifier. Two dedicated accounts; creates one persistent,
// clearly labeled test organization, one invitation and membership audit history.
// No existing organization is mutated. No secret or provider payload is printed.
import {readFileSync} from 'node:fs';
import {randomUUID} from 'node:crypto';
import {pathToFileURL} from 'node:url';
import {CompactEncrypt,importJWK} from 'jose';
const base='https://talaworks-api.ceintelly.com/api/v1';
const uuid=/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i;
const validId=x=>typeof x==='string'&&uuid.test(x);
const assert=(ok)=>{if(!ok)throw Error('Acceptance assertion failed');};
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
export async function verifyOrganization(input,{fetcher=fetch,pause=delay,makeLabel=()=>`TalaWorks acceptance ${new Date().toISOString()} ${randomUUID().slice(0,8)}`}={}){
 const checks={},cleanup={};let stage='input',proof,oid,iid,owner,member,fixture,created=false,revoked=false,accepted=false,inviteAttempted=false,acceptAttempted=false,createAttempted=false;
 // The shared native acceptance bucket allows 20 calls/minute. Split the
 // sequence into two batches and reserve capacity for failure cleanup.
 let batch=0;
 async function call(path,{method='GET',body,token,operator=true}={}){
  if(operator&&batch>=14){await pause(65000);batch=0;}
  if(operator)batch++;
  return fetcher(base+path,{method,headers:{...(operator?{'x-talaworks-operator-proof':proof}:{}),...(token?{authorization:'Bearer '+token}:{}),...(body===undefined?{}:{'content-type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)}),signal:AbortSignal.timeout(10000),redirect:'error',cache:'no-store'});
 }
 async function check(name,path,opts={},expected=[200],read=true){
  stage=name;const r=await call(path,opts);checks[name]=r.status;
  assert(expected.includes(r.status)&&r.headers.get('cache-control')==='no-store');
  if(!read){await r.body?.cancel();return;}
  return r.json();
 }
 async function signIn(account,tag){
  const c=await check(tag+'Challenge','/auth/encryption-key');
  assert(c.version===1&&c.audience==='talaworks:auth:v1'&&validId(c.challenge)&&Date.parse(c.expiresAt)>Date.now()&&c.publicKey?.kty==='RSA'&&c.publicKey?.e==='AQAB'&&typeof c.publicKey?.n==='string'&&c.publicKey.n.length>=512&&typeof c.publicKey.kid==='string');
  const encryptedPayload=await new CompactEncrypt(new TextEncoder().encode(JSON.stringify({audience:c.audience,challenge:c.challenge,email:account.email,purpose:'sign-in',password:account.password}))).setProtectedHeader({alg:'RSA-OAEP-256',enc:'A256GCM',kid:c.publicKey.kid}).encrypt(await importJWK(c.publicKey,'RSA-OAEP-256'));
  account.password='';
  const signed=await check(tag+'SignIn','/auth/sign-in',{method:'POST',body:{version:1,encryptedPayload}});
  // Record the token before assertions so a malformed success can still be logged out.
  const session={token:typeof signed.accessToken==='string'?signed.accessToken:undefined,id:signed.principal?.principalId,loggedOut:false};
  if(tag==='owner')owner=session;else member=session;
  assert(session.token&&validId(session.id)&&validId(signed.session?.sessionId)&&signed.session?.principalId===session.id&&signed.user?.email?.toLowerCase()===account.email.trim().toLowerCase()&&signed.refreshToken===undefined);
  return session;
 }
 function organization(value){
  assert(value&&validId(value.organizationId)&&value.organizationId===oid&&value.displayName===fixture&&value.ownerPrincipalId===owner.id&&value.status==='active'&&Array.isArray(value.memberships)&&value.retentionFloor&&typeof value.retentionFloor==='object'&&!Array.isArray(value.retentionFloor));
  return value;
 }
 const hasOrg=(list)=>Array.isArray(list)&&list.some(x=>x.organizationId===oid);
 const memberRecord=(org,id)=>org.memberships.find(x=>x.principalId===id&&x.organizationId===oid);
 function permissions(value,isOwner){
  const p=value?.permissions;assert(p&&p.isActiveOwner===isOwner&&p.canManageOrgSettings===isOwner&&p.canManageDirectory===isOwner&&p.canManageRetentionFloor===isOwner&&p.canCreateGroups===isOwner);
 }
 async function signOut(account,tag){
  const out=await check(tag+'SignOut','/auth/sign-out',{method:'POST',body:{},token:account.token});
  assert(out.status==='signed_out');account.loggedOut=true;
 }
 try{
  assert(input?.retainTestOrganization===true&&typeof input.proof==='string'&&/^[a-f0-9]{64}$/.test(input.proof));
  for(const a of [input.owner,input.member])assert(typeof a?.email==='string'&&a.email.trim()&&typeof a.password==='string'&&a.password);
  assert(input.owner.email.trim().toLowerCase()!==input.member.email.trim().toLowerCase());
  proof=input.proof;input.proof='';
  await check('publicDenied','/organizations',{operator:false},[503],false);
  await signIn(input.owner,'owner');await signIn(input.member,'member');assert(owner.id!==member.id);
  const ownerBefore=await check('ownerEmpty','/organizations',{token:owner.token});
  assert(Array.isArray(ownerBefore)&&ownerBefore.length===0);
  const memberBefore=await check('memberEmpty','/organizations',{token:member.token});
  assert(Array.isArray(memberBefore)&&memberBefore.length===0);
  fixture=makeLabel();assert(typeof fixture==='string'&&fixture.startsWith('TalaWorks acceptance ')&&fixture.length<=120);
  createAttempted=true;
  const made=await check('createOrganization','/organizations',{method:'POST',body:{name:fixture},token:owner.token},[201]);
  oid=made?.organizationId;assert(validId(oid));created=true;organization(made);
  assert(memberRecord(made,owner.id)?.status==='active'&&memberRecord(made,owner.id)?.orgGrants?.isOrgOwner===true);
  const route='/organizations/'+oid,invites=route+'/invitations',memberRoute=route+'/members/'+member.id;
  const detail=await check('ownerDetail',route,{token:owner.token});organization(detail.organization);permissions(detail,true);
  await check('nonmemberDenied',route,{token:member.token},[403],false);
  inviteAttempted=true;
  const inv=await check('inviteMember',invites,{method:'POST',body:{email:input.member.email.trim(),createGroups:false},token:owner.token},[201]);iid=inv.invitationId;assert(validId(iid)&&inv.status==='pending');
  const accept='/invitations/'+iid+'/accept';
  await check('wrongRecipientDenied',accept,{method:'POST',body:{},token:owner.token},[403],false);
  const listed=await check('memberInvitations','/invitations',{token:member.token});
  assert(Array.isArray(listed)&&listed.some(x=>x.invitationId===iid&&x.organizationId===oid&&x.organizationName===fixture&&Date.parse(x.expiresAt)>Date.now()));
  // Wrong-recipient denial must precede legitimate acceptance; no retries on mutations.
  acceptAttempted=true;
  const joined=await check('acceptInvitation',accept,{method:'POST',body:{},token:member.token});accepted=true;
  organization(joined);assert(joined.memberships.length===1&&memberRecord(joined,member.id)?.status==='active'&&memberRecord(joined,member.id)?.orgGrants?.isOrgOwner===false);
  const memberDetail=await check('memberDetail',route,{token:member.token});organization(memberDetail.organization);permissions(memberDetail,false);assert(memberDetail.organization.memberships.length===1&&memberRecord(memberDetail.organization,member.id)?.status==='active');
  assert(hasOrg(await check('memberListed','/organizations',{token:member.token})));
  await check('memberOwnerCommandDenied',memberRoute,{method:'DELETE',token:member.token},[403],false);
  const result=await check('revokeMember',memberRoute,{method:'DELETE',token:owner.token});organization(result);assert(memberRecord(result,member.id)?.status==='revoked');revoked=true;
  await check('revokedMemberDenied',route,{token:member.token},[403],false);
  const after=await check('revokedMemberList','/organizations',{token:member.token});assert(Array.isArray(after)&&!hasOrg(after));
  await signOut(member,'member');await signOut(owner,'owner');
  return {accepted:true,checks,fixture:{label:fixture,organizationRetained:true,membershipRevoked:true}};
 }catch{
  // If an accept may have succeeded, attempt cleanup only for the organization
  // created in this invocation, never on a caller-supplied organization ID.
  if(created&&acceptAttempted&&!revoked&&owner?.token&&!owner.loggedOut&&member?.id){
   try{const r=await call('/organizations/'+oid+'/members/'+member.id,{method:'DELETE',token:owner.token});cleanup.revoke=r.status;await r.body?.cancel();if(r.status===200)revoked=true;}catch{cleanup.revoke=503;}
  }
  for(const [tag,a] of [['member',member],['owner',owner]])if(a?.token&&!a.loggedOut){
   try{const r=await call('/auth/sign-out',{method:'POST',body:{},token:a.token});cleanup[tag+'SignOut']=r.status;await r.body?.cancel();}catch{cleanup[tag+'SignOut']=503;}
  }
  return {accepted:false,stage,checks,cleanup,...(createAttempted?{fixture:{label:fixture,organizationRetained:created?'yes':'unknown',invitationMayRemain:inviteAttempted&&!accepted,membershipRevoked:revoked}}:{})};
 }finally{
  proof=undefined;if(owner)owner.token=undefined;if(member)member.token=undefined;
  if(input?.owner)input.owner.password='';if(input?.member)input.member.password='';if(input)input.proof='';
 }
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 try{
  if(process.argv.length!==2||process.stdin.isTTY)throw Error('Protected stdin required');
  const result=await verifyOrganization(JSON.parse(readFileSync(0,'utf8')));
  console.log(JSON.stringify(result));if(!result.accepted)process.exitCode=1;
 }catch{console.log(JSON.stringify({accepted:false,stage:'input',checks:{}}));process.exitCode=1;}
}
