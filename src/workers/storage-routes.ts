// Exact storage contract inventory for the future Worker edge policy.
// This module is NOT installed in the current production entrypoint.
const uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const sub='/api/v1/data-submissions/'+uuid,org='/api/v1/organizations/'+uuid+'/group-directory/'+uuid,staff=sub+'/output-drafts/'+uuid+'/output-reservations',app=sub+'/attachment-reservations';
type Feature='base'|'staffPages'|'staffTransfers'|'releasedPages'|'multipart'|'staffMultipart';
type Framing='none'|'json'|'binary'|'empty';
type Query='none'|'draftPage'|'submittedPage'|'staffPage'|'releasedPage';
export type StorageAdmissionKind='local'|'read'|'write';
export type StorageRoute={feature:Feature;methods:readonly string[];framing:Framing;query:Query;admission:StorageAdmissionKind};
const definitions:readonly [string,Feature,readonly string[],Framing,Query,StorageAdmissionKind][]=[
 [org+'/file-intake-control','base',['GET','POST'],'json','none','local'],
 ['/api/v1/file-intake/'+uuid+'/'+uuid+'/form','base',['GET'],'none','none','local'],
 ['/api/v1/file-intake/'+uuid+'/'+uuid+'/drafts','base',['POST'],'json','none','local'],
 [sub+'/file-commands','base',['POST'],'json','none','local'],
 [sub+'/draft-attachment-pages','base',['GET'],'none','draftPage','local'],
 [sub+'/submitted-attachment-pages','base',['GET'],'none','submittedPage','local'],
 [sub+'/attachments','base',['GET'],'none','none','local'],
 [app+'/'+uuid+'/remove','base',['POST'],'json','none','local'],
 [app,'base',['POST'],'json','none','local'],
 [app+'/'+uuid+'/transfer','base',['POST'],'binary','none','write'],
 [sub+'/submitted-attachments/'+uuid+'/download','base',['GET'],'none','none','read'],
 [sub+'/staff-output-pages','staffPages',['GET'],'none','staffPage','local'],
 [sub+'/staff-output-commands','staffPages',['POST'],'json','none','local'],
 [staff,'staffTransfers',['POST'],'json','none','local'],
 [staff+'/'+uuid+'/transfer','staffTransfers',['POST'],'binary','none','write'],
 [sub+'/output-acknowledgment','releasedPages',['POST'],'json','none','local'],
 [sub+'/approval-output-pages','releasedPages',['GET'],'none','releasedPage','local'],
 [sub+'/approval-outputs/'+uuid+'/download','releasedPages',['GET'],'none','none','read'],
 [app+'/'+uuid+'/multipart','multipart',['POST'],'empty','none','write'],
 [app+'/'+uuid+'/multipart/'+uuid+'/status','multipart',['POST'],'empty','none','read'],
 [app+'/'+uuid+'/multipart/'+uuid+'/(?:finish|commit)','multipart',['POST'],'empty','none','write'],
 [app+'/'+uuid+'/multipart/'+uuid+'/part','multipart',['POST'],'binary','none','write'],
 [staff+'/'+uuid+'/multipart','staffMultipart',['POST'],'empty','none','write'],
 [staff+'/'+uuid+'/multipart/'+uuid+'/status','staffMultipart',['POST'],'empty','none','read'],
 [staff+'/'+uuid+'/multipart/'+uuid+'/(?:finish|commit)','staffMultipart',['POST'],'empty','none','write'],
 [staff+'/'+uuid+'/multipart/'+uuid+'/part','staffMultipart',['POST'],'binary','none','write']
];
const routes=definitions.map(([path,feature,methods,framing,query,admission])=>({pattern:new RegExp('^'+path+'$'),feature,methods,framing,query,admission}));
export function storageRoute(path:string):StorageRoute|undefined{
 const r=routes.find(r=>r.pattern.test(path));return r&&{feature:r.feature,methods:[...r.methods],framing:r.framing,query:r.query,admission:r.admission};
}
// Deliberately exclude legacy unbounded submitted/output lists and output
// management. Their replacement page paths and capability predicates are
// reviewed separately before registration. No generic storage or cleanup route.

// Hosted execution classification is method-specific. Retain the historical
// local classification for older, unregistered candidate callers. All exact
// hosted route/method pairs must participate in distributed admission.
export function hostedStorageAdmission(path:string,method:string):'read'|'write'|undefined{
 const route=storageRoute(path);
 if(!route||!route.methods.includes(method))return;
 if(route.admission!=='local')return route.admission;
 if(method==='GET')return 'read';
 if(method==='POST')return 'write';
}
