// Reproduce the account-email release from the immutable v26 module.
// Accept only that version, and keep every unrelated byte unchanged.
export async function accountEmailRelease(source) {
 const hash = async value => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,'0')).join('');
 if(await hash(source)!=='dbf36c9c532a051005303da706b61ad929c1b0725613125924039f34deb24fb9')throw Error('Unexpected base module');
 function once(a,b){
  if(source.split(a).length!==2)throw Error('Unrecognized module');
  source=source.replace(a,()=>b);
 }
 once('allowedOrigin: origin, groupDirectoryEnabled:', 'allowedOrigin: origin, registrationEnabled: env2.TALAWORKS_WORKER_REGISTRATION_REVIEWED === "true", recoveryEnabled: env2.TALAWORKS_WORKER_RECOVERY_REVIEWED === "true", groupDirectoryEnabled:');
 once('var credentialRoutes =',`function emailAccountRoute(path,env){
 if(['/api/v1/auth/register','/api/v1/auth/verify-email','/api/v1/auth/resend-confirmation'].includes(path)){
  return env.TALAWORKS_WORKER_REGISTRATION_REVIEWED==='true';
 }
 return ['/api/v1/auth/request-recovery','/api/v1/auth/reset-password'].includes(path)
  && env.TALAWORKS_WORKER_RECOVERY_REVIEWED==='true';
}
var credentialRoutes =`);
 once('const identityMethod = routes2.get(path);','const emailAccount = emailAccountRoute(path, env2);\n    const identityMethod = emailAccount ? "POST" : routes2.get(path);');
 once('if (acceptanceOn || scoped || credentialRoutes.has(path))','if (emailAccount || acceptanceOn || scoped || credentialRoutes.has(path))');
 once('"/api/v1/auth/sign-out"].includes(path) || organizationMethods','"/api/v1/auth/sign-out"].includes(path) || emailAccountRoute(path, bindings) || organizationMethods');
 for(const field of ['code','payload.code'])once('/^\\d{6}$/.test('+field+')','/^\\d{6,10}$/.test('+field+')');
 if(await hash(source)!=='33ec868c5263b220b30f0006e6cf3385b65b5080a98da7b4a986a1abd11cea44')throw Error('Unexpected release digest');
 return source;
}
