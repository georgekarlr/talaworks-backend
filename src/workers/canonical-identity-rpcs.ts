// Exact identity RPC inventory and route-owned metadata classification.
export function canonicalIdentityRpcAllowed(name:string,readOnly=false):boolean{
 return ['tw_c2_session','tw_d2_my_attachment_page','tw_d2_my_attachment_status','tw_d2_submitted_attachment_page'].includes(name)
  ||!readOnly&&name==='tw_d2_request_attachment_removal';
}
export function storageMetadataRpcForRoute(path:string,method:string){
 const m=/^\/api\/v1\/data-submissions\/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\/(output-acknowledgment|draft-attachment-pages|submitted-attachment-pages|attachments|attachment-reservations\/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\/remove)$/.exec(path);
 if(!m)return undefined;
 if(method==='GET')switch(m[1]){
  case 'draft-attachment-pages':return 'tw_d2_my_attachment_page' as const;
  case 'submitted-attachment-pages':return 'tw_d2_submitted_attachment_page' as const;
  case 'attachments':return 'tw_d2_my_attachment_status' as const;
 }
 if(method==='POST'&&m[1]==='output-acknowledgment')return 'tw_d2_acknowledge_output' as const;
 if(method==='POST'&&m[1].endsWith('/remove'))return 'tw_d2_request_attachment_removal' as const;
}
