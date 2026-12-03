import {ApiError} from './gateway.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const invalid=()=>{throw new ApiError(400,'INVALID_REQUEST');};
function record(x:unknown):x is Record<string,unknown>{return !!x&&typeof x==='object'&&!Array.isArray(x);}
function keys(x:Record<string,unknown>,s:string){return Object.keys(x).sort().join(',')===s;}
export function intakeInput(b:Record<string,unknown>){
 if(typeof b.expectedRevision!=='number'||!Number.isInteger(b.expectedRevision)||b.expectedRevision<1||b.expectedRevision>=2147483647)return invalid();
 const common={p_revision:b.expectedRevision,p_command:b.command};
 if(b.command==='update_intake'){
  if(!keys(b,'command,expectedRevision,instructions,metadataFields')||typeof b.instructions!=='string'||b.instructions.length>2000||!Array.isArray(b.metadataFields)||b.metadataFields.length>12)return invalid();
  const ids=new Set<string>();
  for(const f of b.metadataFields){
   if(!record(f)||!keys(f,'id,label,required,type')||typeof f.id!=='string'||!uuid.test(f.id)||ids.has(f.id.toLowerCase())||
      typeof f.label!=='string'||!f.label.trim()||f.label.length>80||(typeof f.type!=='string'||!['short_text','long_text','number','date'].includes(f.type))||typeof f.required!=='boolean')return invalid();
   ids.add(f.id.toLowerCase());
  }
  return {...common,p_payload:{instructions:b.instructions.trim(),metadataFields:b.metadataFields.map(f=>({...f,id:f.id.toLowerCase(),label:f.label.trim()}))}};
 }
 if(b.command==='update_eligibility'){
  if(!keys(b,'applicantPrincipalIds,command,confirmScopeChange,expectedRevision,mode')||b.confirmScopeChange!==true||
    (typeof b.mode!=='string'||!['allowlist','open_authenticated'].includes(b.mode))||!Array.isArray(b.applicantPrincipalIds)||b.applicantPrincipalIds.length>100||
    b.applicantPrincipalIds.some(x=>typeof x!=='string'||!uuid.test(x))||
    new Set(b.applicantPrincipalIds.map(x=>x.toLowerCase())).size!==b.applicantPrincipalIds.length||
    (b.mode==='open_authenticated'&&b.applicantPrincipalIds.length!==0))return invalid();
  return {...common,p_payload:{confirmScopeChange:true,mode:b.mode,applicantPrincipalIds:b.applicantPrincipalIds.map(x=>x.toLowerCase())}};
 }
 return invalid();
}
