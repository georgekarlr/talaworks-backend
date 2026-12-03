import {ApiError} from './gateway.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const invalid=()=>{throw new ApiError(400,'INVALID_REQUEST');};
const positive=(v:unknown):v is number=>typeof v==='number'&&Number.isInteger(v)&&v>0&&v<2147483647;
const keys=(b:Record<string,unknown>,expected:string)=>Object.keys(b).sort().join(',')===expected;
export function dataIntakeInput(kind:'publish'|'create'|'command',b:Record<string,unknown>){
 if(kind==='publish'){
  if(!keys(b,'expectedRevision,repeatPolicy')||!positive(b.expectedRevision)||typeof b.repeatPolicy!=='string'||!['no_repeat','after_closure','concurrent'].includes(b.repeatPolicy))return invalid();
  return {p_revision:b.expectedRevision,p_repeat:b.repeatPolicy};
 }
 if(kind==='create'){
  if(!keys(b,'idempotencyKey,ruleVersion')||!positive(b.ruleVersion)||typeof b.idempotencyKey!=='string'||!uuid.test(b.idempotencyKey))return invalid();
  return {p_version:b.ruleVersion,p_key:b.idempotencyKey};
 }
 if(!positive(b.expectedRevision))return invalid();
 if((b.command==='submit'||b.command==='discard')&&keys(b,'command,expectedRevision'))return {p_command:b.command,p_revision:b.expectedRevision,p_values:null};
 if(b.command!=='save'||!keys(b,'command,expectedRevision,values')||!b.values||typeof b.values!=='object'||Array.isArray(b.values))return invalid();
 const values=b.values as Record<string,unknown>;
 if(Object.keys(values).length>12||Buffer.byteLength(JSON.stringify(values),'utf8')>12000||Object.entries(values).some(([k,v])=>!uuid.test(k)||!(v===null||(typeof v==='string'&&v.length<=2000)||(typeof v==='number'&&Number.isFinite(v)&&Math.abs(v)<=1e12))))return invalid();
 return {p_command:'save',p_revision:b.expectedRevision,p_values:values};
}
