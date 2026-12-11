// Identity calls retained by the native storage application bridge.
// Never accept the unbounded legacy attachment list or arbitrary RPC names.
export function canonicalIdentityRpcAllowed(name:string,readOnly=false):boolean{
 return ['tw_c2_session','tw_d2_my_attachment_page','tw_d2_my_attachment_status','tw_d2_submitted_attachment_page'].includes(name)
  ||!readOnly&&name==='tw_d2_request_attachment_removal';
}
