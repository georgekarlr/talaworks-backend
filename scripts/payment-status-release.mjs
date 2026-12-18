// Add only the authenticated annual payment read path to the reviewed API.
export async function paymentStatusRelease(source){
 const hash=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(source))),b=>b.toString(16).padStart(2,'0')).join('');
 if(hash!=='759f3c7d7b4b5712849f2943bc40c61c3dab44983f781a254b0901299f5bffa3')throw Error('Unexpected base');
 const once=(a,b)=>{
  if(source.split(a).length!==2)throw Error('Unrecognized module');
  source=source.replace(a,()=>b);
 };
 once('"tw_c2_php_review", "tw_c2_seat_priority"','"tw_c2_php_review", "tw_c2_annual_payment_status", "tw_c2_seat_priority"');
 once('seat-priority|annual-review)','seat-priority|annual-review|annual-payment)');
 const marker="        if(org3[2]==='annual-review'";
 once(marker,"        if(org3[2]==='annual-payment' && !org3[3] && method==='GET') return json(res,200,await gateway.rpc('tw_c2_annual_payment_status',token,{p_org:oid}));\n"+marker);
 once('var annualReview = new RegExp(', 'var annualPayment = new RegExp("^/api/v1/organizations/" + uuid14 + "/annual-payment$");\nvar annualReview = new RegExp(');
 once('if (path === "/api/v1/pricing/annual") return read2;', 'if (path === "/api/v1/pricing/annual" || annualPayment.test(path)) return read2;');
 return source;
}
