// Narrow upgrade for the verified production Worker. Abort on source drift.
export async function annualRelease(source){
 const hash = async value => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,'0')).join('');
 if(await hash(source)!=='8dd1aa9989af96bc847f8b2b3bcfc066ccf84d86ed6c6b9c470e614e5344e3f9')throw Error('Unexpected base');
 function once(a,b){
  if(source.split(a).length!==2)throw Error('Unrecognized module');
  source=source.replace(a,()=>b);
 }
 once('"tw_c2_create_org", "tw_c2_invite"','"tw_c2_create_org", "tw_c2_seat_priority", "tw_c2_invite"');
 once(' + "/invitations$");',' + "/(?:invitations|seat-priority)$");');
 once('(?:\\/(invitations|members)', '(?:\\/(invitations|members|seat-priority)');
 const marker='        if (org3[2] === "invitations" && !org3[3] && method === "POST") {';
 once(marker,`        if (org3[2] === "seat-priority" && !org3[3] && method === "POST") {
          const data = await body(req);
          if (!data || Object.keys(data).sort().join(",") !== "priority,revision" ||
              !Number.isSafeInteger(data.revision) || data.revision < 0 || data.revision >= 2147483647 ||
              !Array.isArray(data.priority) || data.priority.length>500 ||
              data.priority.some(x=>typeof x!=="string") || new Set(data.priority).size!==data.priority.length)
            throw new ApiError(400,"INVALID_REQUEST");
          return json(res,200,await gateway.rpc("tw_c2_seat_priority",token,{
            p_org:oid,p_revision:data.revision,p_priority:data.priority.map(x=>id12(x))
          }));
        }
`+marker);
 return source;
}
