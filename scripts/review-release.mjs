// Deterministic upgrade of the production module. Preserve all non-billing paths.
export async function reviewRelease(source){
 const hash = async value => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,'0')).join('');
 if(await hash(source)!=='7cc6e47da9c52393e3a64b1c8150b79378cd60bdb14a6bbef94cfd1cea28e46e')throw Error('Unexpected base');
 function once(a,b){
  if(source.split(a).length!==2)throw Error('Unrecognized module');
  source=source.replace(a,()=>b);
 }
 once('"tw_c2_create_org", "tw_c2_seat_priority"', '"tw_c2_create_org", "tw_c2_php_review", "tw_c2_seat_priority"');
 once('(invitations|members|seat-priority)','(invitations|members|seat-priority|annual-review)');
 once('var invite = new RegExp(', 'var annualReview = new RegExp("^/api/v1/organizations/" + uuid14 + "/annual-review$");\nvar invite = new RegExp(');
 once('if (path === "/api/v1/organizations") return readWrite3;', 'if (path === "/api/v1/organizations" || annualReview.test(path)) return readWrite3;');
 const marker='        if (org3[2] === "seat-priority"';
 once(marker,`        if(org3[2]==='annual-review' && !org3[3] && (method==='GET'||method==='POST')) {
          const data=method==='POST'?await body(req):null;
          if(method==='POST'&&(!data||Object.keys(data).sort().join(',')!=='additionalDatabaseGb,managedStorageTb,revision,staffSeats,version'||
             ![data.revision,data.version,data.staffSeats,data.additionalDatabaseGb,data.managedStorageTb].every(x=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=0)||
             Number(data.version)>2147483647||Number(data.revision)>2147483645||Number(data.staffSeats)>999999999||Number(data.additionalDatabaseGb)>100000||Number(data.managedStorageTb)>1000))
            throw new ApiError(400,'INVALID_REQUEST');
          return json(res,200,await gateway.rpc('tw_c2_php_review',token,{
            p_org:oid,p_version:data?.version??null,p_revision:data?.revision??null,p_staff:data?.staffSeats??null,
            p_db:data?.additionalDatabaseGb??null,p_tb:data?.managedStorageTb??null
          }));
        }
`+marker);
 once('"tw_c2_version", "tw_c2_issue_challenge"', '"tw_c2_version", "tw_c2_annual_prices", "tw_c2_issue_challenge"');
 once('      const token = bearer(req);','      if(path==="/api/v1/pricing/annual"&&method==="GET")return json(res,200,await gateway.publicRpc("tw_c2_annual_prices",{}));\n      const token = bearer(req);');
 once('function organizationMethods(path) {','function organizationMethods(path) {\n  if (path === "/api/v1/pricing/annual") return read2;');
 return source;
}
