import {parseVolumeBindings,type VolumeBinding} from './attachment-volume.ts';
import {readFileSync,openSync,fstatSync,closeSync,constants} from 'node:fs';
import {isAbsolute} from 'node:path';
import {parseByosTransferConfig,buildDestinationManifest,type ByosTransferConfig} from './destination-manifest.ts';
const fail=():never=>{throw Error('ATTACHMENT_RUNTIME_CONFIGURATION_INVALID');};
export type RuntimeConfig={volumes?:VolumeBinding[];host:string;port:number;database:string;user:'tw_attachment_api_login';password:string;ca:string;stores:ByosTransferConfig[];byosStores:ByosTransferConfig[]};
type Env=Record<string,string|undefined>;
export function protectedFile(path:string,max:number){
 if(!isAbsolute(path))return fail();
 const fd=openSync(path,constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK);
 try{
  const stat=fstatSync(fd);
  if(!stat.isFile()||stat.size<1||stat.size>max||(stat.mode&0o077)!==0)return fail();
  const value=readFileSync(fd,'utf8');
  if(Buffer.byteLength(value)>max)return fail();
  return value;
 }finally{closeSync(fd);}
}
export function attachmentRuntimeConfig(env:Env,read=protectedFile):RuntimeConfig|null{
 if(env.TALAWORKS_ATTACHMENT_TRANSFER_ENABLED===undefined||env.TALAWORKS_ATTACHMENT_TRANSFER_ENABLED==='false')return null;
 if(env.TALAWORKS_ATTACHMENT_TRANSFER_ENABLED!=='true'||env.TALAWORKS_ATTACHMENT_RUNTIME_REVIEWED!=='true')return fail();
 for(const key of ['TALAWORKS_GROUP_DIRECTORY_ENABLED','TALAWORKS_GROUP_INTAKE_SETTINGS_ENABLED','TALAWORKS_DATA_INTAKE_ENABLED','TALAWORKS_DATA_PROCESSING_ENABLED','TALAWORKS_ATTACHMENT_PLANNING_ENABLED'])if(env[key]!=='true')return fail();
 // Deliberately direct Supabase Postgres only, verified against the configured Auth project.
 // No generic connection string, transaction pooler, SSL overrides or admin login.
 const project=new URL(env.SUPABASE_URL??'');
 if(project.protocol!=='https:'||!/^([a-z0-9]{20})\.supabase\.co$/.test(project.hostname)||project.port||project.username||project.password||project.pathname!=='/'||project.search||project.hash||!env.SUPABASE_PUBLISHABLE_KEY)return fail();
 const host='db.'+project.hostname;
 const password=read(env.TALAWORKS_ATTACHMENT_DB_PASSWORD_FILE??'',4096).trim();
 const ca=read(env.TALAWORKS_ATTACHMENT_DB_CA_FILE??'',65536);
 if(password.length<20||/[\u0000-\u001f\u007f]/.test(password)||!ca.includes('-----BEGIN CERTIFICATE-----'))return fail();
 if(env.TALAWORKS_ATTACHMENT_VOLUME_FILE){
  if(env.TALAWORKS_ATTACHMENT_VOLUME_REVIEWED!=='true'||env.TALAWORKS_ATTACHMENT_DESTINATIONS_FILE||
     (env.TALAWORKS_BYOS_RUNTIME_ENABLED??'false')!=='false'||env.TALAWORKS_FILE_LIFECYCLE_ENABLED!=='true')return fail();
  const volumes=parseVolumeBindings(JSON.parse(read(env.TALAWORKS_ATTACHMENT_VOLUME_FILE,65536)));
  return {host,port:5432,database:'postgres',user:'tw_attachment_api_login',password,ca,stores:[],byosStores:[],volumes};
 }
 if(env.TALAWORKS_ATTACHMENT_VOLUME_REVIEWED==='true')return fail();
 const raw:unknown=JSON.parse(read(env.TALAWORKS_ATTACHMENT_DESTINATIONS_FILE??'',65536));
 if(!Array.isArray(raw)||raw.length>32)return fail();
 const stores=raw.map(parseByosTransferConfig);
 const byosFlag=env.TALAWORKS_BYOS_RUNTIME_ENABLED??'false';
 if(byosFlag!=='false'&&byosFlag!=='true')return fail();
 let byosStores:ByosTransferConfig[]=[];
 if(byosFlag==='true'){
  const byosRaw:unknown=JSON.parse(read(env.TALAWORKS_BYOS_TRANSFER_FILE??'',65536));
  if(!Array.isArray(byosRaw)||byosRaw.length<1||byosRaw.length>32)return fail();
  byosStores=byosRaw.map(parseByosTransferConfig);
 }
 buildDestinationManifest(stores,byosStores);
 return {host,port:5432,database:'postgres',user:'tw_attachment_api_login',password,ca,stores,byosStores};
}
