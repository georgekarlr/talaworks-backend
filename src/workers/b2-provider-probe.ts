import {createB2Access} from '../storage/b2-private-store.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig} from '../storage/destination-manifest.ts';

type Env=Record<string,unknown>;
type Result={status:'disabled'|'verified'|'unconfirmed'};
/** Operator-only candidate. No HTTP route, arbitrary destination input, object reads or writes. */
export async function probeWorkerB2(env:Env,http:typeof fetch=fetch,signal=AbortSignal.timeout(30000)):Promise<Result>{
 if(env.TALAWORKS_B2_PROBE_REVIEWED!=='true')return {status:'disabled'};
 try{
  if(signal.aborted||Object.entries(env).some(([k,v])=>k.startsWith('TALAWORKS_')&&k.endsWith('_ENABLED')&&v!==undefined&&v!=='false'))return {status:'unconfirmed'};
  if(typeof env.TALAWORKS_B2_PROBE_CONFIG!=='string'||env.TALAWORKS_B2_PROBE_CONFIG.length>16384)return {status:'unconfirmed'};
  const config=byosTransferAdapterConfig(parseScopedByosKeyConfig(JSON.parse(env.TALAWORKS_B2_PROBE_CONFIG)));
  await createB2Access(config,http,false,true).authorize(signal);
  return {status:signal.aborted?'unconfirmed':'verified'};
 }catch{return {status:'unconfirmed'};}
}
