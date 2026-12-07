import type {IdentityRuntime} from '../http/identity-runtime.ts';
import {ApiError} from '../http/gateway.ts';
import {credentialInitializationStages,type CredentialInitializationStage} from '../http/credentials.ts';

export type InitializationStage='configuration'|'credentialInitialization'|'httpAdapter'|'initialized'|CredentialInitializationStage;
export const readinessFailureStages=['configuration','credentialInitialization','httpAdapter','providerRequest','providerVersion',...credentialInitializationStages] as const;
type FailureStage=typeof readinessFailureStages[number];

// Fixed internal operations. Only the verified operator policy can project
// the allowlisted diagnostic header; no raw exception or provider payload.
export async function nativeIdentityProbe(path:string,runtime:IdentityRuntime,initialization:InitializationStage='initialized'):Promise<Response>{
 const status=(code:number,stage?:FailureStage)=>new Response(null,{status:code,headers:{'cache-control':'no-store',...(stage?{'x-talaworks-internal-readiness-stage':stage}:{})}});
 try{
  if(path==='/health')return status(200);
  const {gateway,credentials}=runtime;
  if(!gateway||!credentials)return status(503,initialization==='initialized'?'credentialInitialization':initialization);
  if(path==='/ready'){
   try{return await gateway.ready()?status(200):status(503,'providerVersion');}
   catch{return status(503,'providerRequest');}
  }
  if(path==='/api/v1/auth/options')return status(200);
  if(path==='/api/v1/auth/encryption-key'){await credentials.issue();return status(200);}
  return status(404);
 }catch(error){return status(error instanceof ApiError&&[400,401,403,429,503].includes(error.status)?error.status:503);}
}
