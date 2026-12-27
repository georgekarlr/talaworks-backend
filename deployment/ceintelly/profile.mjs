import {billingRpc} from './activation.mjs';

const fields={buyer:150,email:254,address:240,tin:18,branch:5};
export function validate(input){
  if(!input||typeof input!=='object'||Array.isArray(input)||
    Object.keys(input).some(k=>k!=='revision'&&k!=='kind'&&!Object.hasOwn(fields,k))||
    !Number.isSafeInteger(input.revision)||input.revision<0||input.revision>=2147483647)return null;
  const {kind}=input;
  if(kind!=null&&!['individual','business','institution','government'].includes(kind))return null;
  const result={revision:input.revision,...(kind?{kind}:{})};
  for(const [key,max] of Object.entries(fields)){
    const s=input[key];
    if(typeof s!=='string'||s.length>max||/[\x00-\x1f\x7f-\x9f]/.test(s))return null;
    result[key]=s.trim();
  }
  const {buyer,email,tin,branch}=result;
  if((kind&&kind!=='individual'&&(!tin||!result.address))||!buyer||!/^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$/.test(email)||
    (tin&&!/^(?=(?:[^0-9]*[0-9]){9,})[0-9]+(?:-[0-9]+)*$/.test(tin))||
    (branch&&(!tin||!/^\d{3,5}$/.test(branch))))return null;
  return result;
}

// The caller supplies the owner-checked organization returned by the existing API.
export async function profileFor(env,o,action,input){
  const profile=action==='save'?validate(input):undefined;
  if(profile===null||(action==='save'&&!profile.kind))return {status:422};
  const result=await billingRpc(env,{action,account_id:o.ownerPrincipalId,organization_id:o.organizationId,profile});
  if(result.conflict)return {status:409};
  if(result.profile===null&&action==='read')return {status:200,profile:null};
  const saved=validate(result.profile);
  if(!saved||!saved.revision||(profile&&saved.revision!==profile.revision+1))throw Error('Billing response invalid');
  return {status:200,profile:saved};
}
