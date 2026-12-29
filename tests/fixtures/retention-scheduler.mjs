import {createHash} from 'node:crypto';
import {runRetention} from '../../deployment/document-edits/retention.mjs';
import {managedKey,matchesManagedBucket} from '../../src/storage/managed-application-key.ts';
import {documentRemovalStore} from '../../src/storage/b2-private-store.ts';

// The scheduler, signer, SQL and removal adapter run unchanged. No network fallback.
export function retentionScheduler(db,key,fileName) {
  const env={
    TALAWORKS_GROUP_STORAGE_RELEASE:'guided-v1', SUPABASE_URL:'https://fixture.supabase.co',
    SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test', TALAWORKS_OWNER_FILE_PROOF:key.toString('hex'),
    TALAWORKS_B2_KEY_ID:'test', TALAWORKS_B2_APPLICATION_KEY:'x'.repeat(32),
    TALAWORKS_B2_BUCKET_PIN:createHash('sha256').update('test:bucket:talaworks-production').digest('hex')
  };
  for(const gate of ['API','PUBLIC_API','ATTACHMENT_PLANNING','DATA_INTAKE','DATA_PROCESSING']){
    env['TALAWORKS_WORKER_'+gate+'_REVIEWED']='true';
  }
  const calls={claims:[],finishes:[],deletes:[],versions:[],unfinished:[]};
  let present=true;
  async function http(url,{body}) {
    const data=JSON.parse(body??'{}');
    if(url===env.SUPABASE_URL+'/rest/v1/rpc/tw_rejected_cleanup_v1'){
      const [row]=(await db.query('select public.tw_rejected_cleanup_v1($1,$2) v',[data.p_body,data.p_mac])).rows;
      const cmd=JSON.parse(data.p_body);
      if(cmd.action==='claim') calls.claims.push(row.v);
      else calls.finishes.push(cmd.job);
      return Response.json(row.v);
    }
    switch(new URL(url).pathname.split('/').pop()){
      case 'b2_authorize_account':
        return Response.json({authorizationToken:'test',accountId:'test',apiInfo:{storageApi:{
          apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',
          allowed:{buckets:[{id:'bucket'}],namePrefix:null,
            capabilities:['listBuckets','listFiles','readFiles','writeFiles','deleteFiles']}
        }}});
      case 'b2_list_buckets':
        return Response.json({buckets:[{bucketId:'bucket',bucketType:'allPrivate',
          bucketName:'talaworks-production',accountId:'test'}]});
      case 'b2_list_file_versions':
        calls.versions.push(data.prefix);
        return Response.json({nextFileName:null,nextFileId:null,files:present?
          [{fileName,bucketId:'bucket',action:'upload',fileId:'version'}]:[]});
      case 'b2_list_unfinished_large_files':
        calls.unfinished.push(data.namePrefix);
        return Response.json({files:[],nextFileId:null});
      case 'b2_delete_file_version':
        calls.deletes.push(data);
        if(data.fileName===fileName && data.fileId==='version') present=false;
        throw Error('Simulated lost response after provider deletion');
      default: throw Error('Unexpected request in retention fixture');
    }
  }
  return {calls,run:()=>runRetention(env,{managedKey,matchesManagedBucket,documentRemovalStore},http)};
}
