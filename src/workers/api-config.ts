import {deviceEnabled} from './device-session.mjs';
import {attachmentPlanningReviewed} from './attachment-planning-routes.ts';
import {dataReview} from './data-routes.ts';
import {groupReview} from './group-routes.ts';
import type {OnlineConfig} from '../http/gateway.ts';

// Reviewed identity through D2 planning only. File transfer and other feature flags stay off.
export function readWorkerApiConfig(env:Record<string,unknown>):OnlineConfig|undefined {
 if(env.TALAWORKS_WORKER_API_REVIEWED!=='true') return undefined;
 for(const [name,value] of Object.entries(env)) {
  if(name.startsWith('TALAWORKS_')&&name.endsWith('_ENABLED')&&value!=='false'&&value!==undefined) return undefined;
 }
 const url=env.SUPABASE_URL,key=env.SUPABASE_PUBLISHABLE_KEY,origin=env.FRONTEND_ORIGIN;
 const privateKeyPem=env.TALAWORKS_AUTH_PRIVATE_KEY_PEM,keyId=env.TALAWORKS_AUTH_KEY_ID,challengeSecret=env.TALAWORKS_AUTH_CHALLENGE_SECRET;
 if(typeof url!=='string'||typeof key!=='string'||typeof origin!=='string'||typeof privateKeyPem!=='string'||typeof keyId!=='string'||typeof challengeSecret!=='string')return undefined;
 try{
  const u=new URL(url),o=new URL(origin);
  if(u.protocol!=='https:'||!(/^[a-z0-9]+\.supabase\.co$/.test(u.hostname))||u.origin!==url||o.protocol!=='https:'||o.origin!==origin)return undefined;
  if(!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key)||!privateKeyPem.trim()||privateKeyPem.length>16384||!(/^[A-Za-z0-9_-]{1,80}$/.test(keyId))||!(/^[0-9a-f]{64}$/.test(challengeSecret)))return undefined;
  const groups=groupReview(env),data=dataReview(env);
  return {url,publishableKey:key,allowedOrigin:origin,
   renewalEnabled:deviceEnabled(env),deviceSessionsEnabled:deviceEnabled(env),
   registrationEnabled:env.TALAWORKS_WORKER_REGISTRATION_REVIEWED==='true',
   recoveryEnabled:env.TALAWORKS_WORKER_RECOVERY_REVIEWED==='true',
   groupDirectoryEnabled:groups.directory,groupIntakeSettingsEnabled:groups.intake,dataIntakeEnabled:data.data,dataProcessingEnabled:data.processing,receiptLookupEnabled:data.receiptLookup,repeatStatusEnabled:data.repeatStatus,applicantPagesEnabled:data.applicantPages,receivedPagesEnabled:data.receivedPages,
   receivedClosureEnabled:data.processing&&env.TALAWORKS_WORKER_RECEIVED_CLOSURE_REVIEWED==='true',
   attachmentPlanningEnabled:attachmentPlanningReviewed(env),organizationRoutesReviewed:env.TALAWORKS_WORKER_ORGANIZATION_REVIEWED==='true',credentialConfig:{privateKeyPem,keyId,challengeSecret}};
 }catch{return undefined;}
}
