import {attachmentPlanInput} from './attachment-plan.ts';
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

export function approvalPublicationInput(input:Record<string,unknown>){
 if(!keys(input,'approval,confirm,expectedRevision,repeatPolicy')||input.confirm!==true)return invalid();
 const base=dataIntakeInput('publish',{expectedRevision:input.expectedRevision,repeatPolicy:input.repeatPolicy});
 const rule=input.approval as Record<string,unknown>;
 if(!rule||typeof rule!=='object'||Array.isArray(rule)||!keys(rule,'destinationId,policy,requireAcknowledgment,slots')||
    typeof rule.requireAcknowledgment!=='boolean'||!Array.isArray(rule.slots))return invalid();
 const {policy,destinationId,requireAcknowledgment}=rule;
 if(policy==='status_only'){
  if(destinationId!==null||rule.slots.length||requireAcknowledgment)return invalid();
  return {...base,p_policy:policy,p_destination:null,p_slots:[],p_ack:false,p_confirm:true};
 }
 if((policy!=='optional_files'&&policy!=='required_files')||typeof destinationId!=='string')return invalid();
 const {slots}=attachmentPlanInput({confirm:true,expectedRevision:input.expectedRevision,mode:'talaworks_managed',destinationId,slots:rule.slots}).p_payload;
 if(slots.some(s=>s.minFiles>0)!==(policy==='required_files'))return invalid();
 return {...base,p_policy:policy,p_destination:destinationId,p_slots:slots,p_ack:requireAcknowledgment,p_confirm:true};
}
