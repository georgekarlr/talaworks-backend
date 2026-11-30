import {createB2PrivateStore,createB2RemovalStore,verifyManagedDestination,verifyRemovalDestination,type B2Config} from './b2-private-store.ts';
import {parseByosConnection,byosFingerprint,requireByosBinding} from './byos-binding.ts';
function configs(input:unknown){
 const c=parseByosConnection(input);
 const common={destinationId:c.destinationId,bucketId:c.bucketId,prefix:c.prefix,expectedAccountId:c.accountId};
 return {connection:c,transfer:{...common,...c.transfer} satisfies B2Config,cleanup:{...common,...c.cleanup} satisfies B2Config};
}
// Only provider authorization and bucket metadata reads. No object operations or DB updates.
export async function inspectByosConnection(input:unknown,signal:AbortSignal,http:typeof fetch=fetch){
 try{
  const {connection,transfer,cleanup}=configs(input);
  await verifyManagedDestination(transfer,signal,http);
  await verifyRemovalDestination(cleanup,signal,http);
  if(signal.aborted)throw Error();
  return {destinationId:connection.destinationId,provider:'b2_native_v4' as const,fingerprint:byosFingerprint(connection),status:'scope_verified' as const};
 }catch{throw Error('BYOS_SCOPE_UNAVAILABLE');}
}
// Candidate composition for a trusted caller with an independently pinned registry binding.
// Not injected into the application runtime. A read-only check is not proof of ownership,
// exclusive write access, successful transfer/deletion, or production readiness.
export async function prepareByosAdapters(input:unknown,pinnedFingerprint:string,signal:AbortSignal,http:typeof fetch=fetch){
 const c=configs(input);
 requireByosBinding(c.connection,pinnedFingerprint);
 const result=await inspectByosConnection(c.connection,signal,http);
 requireByosBinding(c.connection,result.fingerprint);
 return {destinationId:result.destinationId,transfer:createB2PrivateStore(c.transfer,http),cleanup:createB2RemovalStore(c.cleanup,http)};
}
