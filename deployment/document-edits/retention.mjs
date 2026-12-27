import {createHmac, randomUUID} from 'node:crypto';

const id = value => typeof value === 'string' && /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(value);
const hex = value => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value);

// Scheduled only. The database selects and locks the target. No HTTP handler
// forwards arbitrary bodies to this signer.
export async function runRetention(env, {managedKey, matchesManagedBucket, documentRemovalStore}, http = fetch) {
  if (env.TALAWORKS_GROUP_STORAGE_RELEASE !== 'guided-v1' ||
      ['API','PUBLIC_API','ATTACHMENT_PLANNING','DATA_INTAKE','DATA_PROCESSING'].some(k => env['TALAWORKS_WORKER_'+k+'_REVIEWED'] !== 'true') ||
      !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL) ||
      !env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_') || !hex(env.TALAWORKS_OWNER_FILE_PROOF)) return;
  const key = managedKey(env);
  if (!key) return;
  async function rpc(command) {
    const p_body = JSON.stringify({...command, nonce:randomUUID(), expires:Math.floor(Date.now()/1000)+40});
    const p_mac = createHmac('sha256',Buffer.from(env.TALAWORKS_OWNER_FILE_PROOF,'hex'))
      .update('rejected-retention-v1\n'+p_body).digest('hex');
    const r = await http(env.SUPABASE_URL+'/rest/v1/rpc/tw_rejected_cleanup_v1', {
      method:'POST', redirect:'manual', cache:'no-store', signal:AbortSignal.timeout(10000),
      headers:{apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json'},
      body:JSON.stringify({p_body,p_mac})
    });
    if (r.status!==200) throw Error('Retention check failed');
    return r.json();
  }
  for (let i=0; i<3; i++) {
    const target = await rpc({action:'claim'});
    if (target.status==='idle') return;
    const {organizationId,objectId,destinationId,reservationId,generation,job,digest,accountId,bucketId} = target;
    if (target.status!=='pending' || ![organizationId,objectId,destinationId,reservationId,job].every(id) ||
        !hex(digest) || typeof generation!=='string' || !generation ||
        !matchesManagedBucket(accountId,bucketId,'talaworks-production',env.TALAWORKS_B2_BUCKET_PIN)) {
      throw Error('Retention target not verified');
    }
    const store = documentRemovalStore({...key,destinationId,bucketId,expectedAccountId:accountId,prefix:'org-'+organizationId+'/'},http);
    const absent = await store.removeAndVerifyAbsent({objectId,destinationId,generation,reservationId,cleanupKey:job},AbortSignal.timeout(42000));
    if (absent!=='verified_absent') return;
    if ((await rpc({action:'finish',job,digest})).status!=='released') throw Error('Unconfirmed release');
  }
}
