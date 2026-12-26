// Historical offline notification validation only.
const encoder=new TextEncoder();
export async function annualLinkTag(secret,invoice,checkout,payment,amount,paidAt){
  if(typeof secret!=='string'||!secret.trim())throw Error('MISSING_NOTIFICATION_KEY');
  const key=await crypto.subtle.importKey('raw',encoder.encode(secret),{name:'HMAC',hash:'SHA-256'},false,['sign']);
  const message=JSON.stringify(['tw-hosted-qrph-v1',invoice,checkout,payment,amount,paidAt]);
  const tag=await crypto.subtle.sign('HMAC',key,encoder.encode(message));
  return Array.from(new Uint8Array(tag),b=>b.toString(16).padStart(2,'0')).join('');
}
