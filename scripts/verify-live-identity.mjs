// Run locally by an authorized operator against a dedicated, non-privileged
// test account. Input only via stdin. Never pass secrets on the command line.
import {readFileSync} from 'node:fs';
import {CompactEncrypt,importJWK} from 'jose';
const base='https://talaworks-api.ceintelly.com/api/v1';
const checks={};
let stage='input',token,proof,loggedOut=false;
const uuid=/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i;
async function call(path,method='GET',body,authorized=false,operator=true){
 const headers={...(operator?{'x-talaworks-operator-proof':proof}:{}),...(authorized?{authorization:'Bearer '+token}:{}),...(body===undefined?{}:{'content-type':'application/json'})};
 return fetch(base+path,{method,headers,...(body===undefined?{}:{body:JSON.stringify(body)}),signal:AbortSignal.timeout(10000),redirect:'error',cache:'no-store'});
}
async function checked(name,path,method='GET',body,authorized=false,operator=true,expected=[200]){
 stage=name;
 const r=await call(path,method,body,authorized,operator);
 checks[name]=r.status;
 if(!expected.includes(r.status)||r.headers.get('cache-control')!=='no-store'){
  await r.body?.cancel();throw Error('Unexpected response');
 }
 return r;
}
async function discard(r){await r.body?.cancel();}
try{
 if(process.argv.length!==2||process.stdin.isTTY)throw Error('Use protected stdin input');
 const input=JSON.parse(readFileSync(0,'utf8'));
 if(typeof input.proof!=='string'||!/^[a-f0-9]{64}$/.test(input.proof)||typeof input.email!=='string'||!input.email||typeof input.password!=='string'||!input.password)throw Error('Invalid input');
 proof=input.proof;
 await discard(await checked('publicDenied','/auth/encryption-key','GET',undefined,false,false,[503]));
 await discard(await checked('anonymousSessionDenied','/auth/session','GET',undefined,false,true,[401]));
 const c=await (await checked('challenge','/auth/encryption-key')).json();
 if(c.version!==1||c.audience!=='talaworks:auth:v1'||!uuid.test(c.challenge)||Date.parse(c.expiresAt)<=Date.now()||c.publicKey?.kty!=='RSA'||c.publicKey?.e!=='AQAB'||typeof c.publicKey?.n!=='string'||c.publicKey.n.length<512||typeof c.publicKey.kid!=='string')throw Error('Invalid challenge');
 const encryptedPayload=await new CompactEncrypt(new TextEncoder().encode(JSON.stringify({audience:c.audience,challenge:c.challenge,email:input.email,purpose:'sign-in',password:input.password}))).setProtectedHeader({alg:'RSA-OAEP-256',enc:'A256GCM',kid:c.publicKey.kid}).encrypt(await importJWK(c.publicKey,'RSA-OAEP-256'));
 input.password='';input.proof='';
 const signed=await (await checked('signIn','/auth/sign-in','POST',{version:1,encryptedPayload})).json();
 if(typeof signed.accessToken==='string')token=signed.accessToken;
 if(!token||!uuid.test(signed.principal?.principalId||'')||!uuid.test(signed.session?.sessionId||'')||signed.session?.principalId!==signed.principal.principalId||signed.refreshToken!==undefined)throw Error('Invalid sign-in contract');
 const session=await (await checked('session','/auth/session','GET',undefined,true)).json();
 if(session.principal?.principalId!==signed.principal.principalId||session.session?.sessionId!==signed.session.sessionId)throw Error('Session mismatch');
 const out=await (await checked('signOut','/auth/sign-out','POST',{},true)).json();
 if(out.status!=='signed_out')throw Error('Invalid sign-out contract');
 loggedOut=true;
 await discard(await checked('revokedSessionDenied','/auth/session','GET',undefined,true,true,[401,403]));
 console.log(JSON.stringify({accepted:true,checks}));
}catch{
 if(token&&!loggedOut){try{const r=await call('/auth/sign-out','POST',{},true);checks.cleanup=r.status;await r.body?.cancel();}catch{checks.cleanup=503;}}
 console.log(JSON.stringify({accepted:false,stage,checks}));process.exitCode=1;
}finally{token=undefined;proof=undefined;}
