// Use only with the production v27 module and the adjacent device handler.
export async function deviceRelease(source,handler){
 const hash = async value => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,'0')).join('');
 if(await hash(source)!=='33ec868c5263b220b30f0006e6cf3385b65b5080a98da7b4a986a1abd11cea44')throw Error('Unexpected base module');
 function once(a,b){
  if(source.split(a).length!==2)throw Error('Unrecognized module');
  source=source.replace(a,()=>b);
 }
 once('needsPassword = purpose === "sign-in"', 'needsPassword = purpose === "device-sign-in" || purpose === "sign-in"');
 const start=source.indexOf('      if (renewing.has(expected.sessionId))');
 const end=source.indexOf('\n    },',start);
 if(start<0||end<start)throw Error('Missing rotation');
 const rotation=source.slice(start,end);
 once(rotation,'      return rotateBoundSession(expected,refreshToken);');
 once('  const renewing = /* @__PURE__ */ new Set();','  const renewing = /* @__PURE__ */ new Set();\n  async function rotateBoundSession(expected,refreshToken){\n      if(config2.renewalEnabled!==true||!validRefreshToken(refreshToken)) throw new ApiError(401,"SIGN_IN_REQUIRED");\n'+rotation+'\n  }');
 once('    verify,\n    async verifiedTransferActor','    rotateBoundSession,\n    verify,\n    async verifiedTransferActor');
 once('function readWorkerApiConfig(env2)',handler.replaceAll('export function ','function ').replaceAll('export async function ','async function ')+'\nfunction readWorkerApiConfig(env2)');
 once('allowedOrigin: origin, registrationEnabled:', 'allowedOrigin: origin, renewalEnabled: deviceEnabled(env2), deviceSessionsEnabled: deviceEnabled(env2), registrationEnabled:');
 once('registrationAvailable: Boolean(credentials && config2?.registrationEnabled),','registrationAvailable: Boolean(credentials && config2?.registrationEnabled), ...credentials && config2?.deviceSessionsEnabled === true ? {deviceSessionsAvailable:true} : {},');
 once('async function dispatchDirectApi(request, env2, frontend, dispatch, probe)', 'async function dispatchDirectApi(request, env2, frontend, dispatch, probe, deviceIdentity)');
 once('    const emailAccount = emailAccountRoute(path, env2);','    const device = deviceAction(path);\n    if(publicOn && device) return await serveDevice(request,env2,frontend,deviceIdentity,device,limit,normalizeIdentityPost);\n    const emailAccount = emailAccountRoute(path, env2);');
 once(' || emailAccountRoute(path, bindings) ||',' || deviceAction(path) || emailAccountRoute(path, bindings) ||');
 once('config.allowedOrigin, base);','config.allowedOrigin, base, undefined, identity);');
 if(await hash(source)!=='8dd1aa9989af96bc847f8b2b3bcfc066ccf84d86ed6c6b9c470e614e5344e3f9')throw Error('Unexpected device module');
 return source;
}
