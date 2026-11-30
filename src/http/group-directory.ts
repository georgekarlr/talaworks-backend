import { ApiError } from './gateway.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const validId=(v:unknown):v is string=>typeof v==='string'&&uuid.test(v);
const roles=new Set(['Manager','Processor','Approver','Viewer']);
export function groupDirectoryInput(kind:'create'|'command',b:Record<string,unknown>){
  const invalid=()=>{throw new ApiError(400,'INVALID_REQUEST');};
  if(kind==='create'){
    if(Object.keys(b).sort().join(',')!=='displayName,idempotencyKey'||typeof b.displayName!=='string'||!b.displayName.trim()||b.displayName.trim().length>120||!validId(b.idempotencyKey))return invalid();
    return {p_name:b.displayName.trim(),p_key:b.idempotencyKey};
  }
  const command=b.command,assign=command==='assign_role';
  if(command!=='assign_role'&&command!=='revoke_role'&&command!=='transfer_owner')return invalid();
  if(Object.keys(b).sort().join(',')!==(assign?'command,expectedRevision,preset,targetPrincipalId':'command,expectedRevision,targetPrincipalId')||
    typeof b.expectedRevision!=='number'||!Number.isInteger(b.expectedRevision)||b.expectedRevision<1||b.expectedRevision>=2147483647||
    !validId(b.targetPrincipalId)||(assign&&(typeof b.preset!=='string'||!roles.has(b.preset))))return invalid();
  return {p_revision:b.expectedRevision,p_command:command,p_target:b.targetPrincipalId,p_preset:assign?b.preset:null};
}
