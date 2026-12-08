// Exact storage contract inventory for the future Worker edge policy.
// This module is NOT installed in the current production entrypoint.
const uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const sub='/api/v1/data-submissions/'+uuid,org='/api/v1/organizations/'+uuid+'/group-directory/'+uuid,staff=sub+'/output-drafts/'+uuid+'/output-reservations',app=sub+'/attachment-reservations';
type Feature='base'|'staffPages'|'staffTransfers'|'releasedPages'|'multipart'|'staffMultipart';
type Framing='none'|'json'|'binary'|'empty';
type Query='none'|'draftPage'|'submittedPage'|'staffPage'|'releasedPage';
export type StorageRoute={feature:Feature;methods:readonly string[];framing:Framing;query:Query};
const definitions:readonly [string,Feature,readonly string[],Framing,Query][]=[
 [org+'/file-intake-control','base',['GET','POST'],'json','none'],
 ['/api/v1/file-intake/'+uuid+'/'+uuid+'/form','base',['GET'],'none','none'],
 ['/api/v1/file-intake/'+uuid+'/'+uuid+'/drafts','base',['POST'],'json','none'],
 [sub+'/file-commands','base',['POST'],'json','none'],
 [sub+'/draft-attachment-pages','base',['GET'],'none','draftPage'],
 [sub+'/submitted-attachment-pages','base',['GET'],'none','submittedPage'],
 [sub+'/attachments','base',['GET'],'none','none'],
 [app+'/'+uuid+'/remove','base',['POST'],'json','none'],
 [app,'base',['POST'],'json','none'],
 [app+'/'+uuid+'/transfer','base',['POST'],'binary','none'],
 [sub+'/submitted-attachments/'+uuid+'/download','base',['GET'],'none','none'],
 [sub+'/staff-output-pages','staffPages',['GET'],'none','staffPage'],
 [sub+'/staff-output-commands','staffPages',['POST'],'json','none'],
 [staff,'staffTransfers',['POST'],'json','none'],
 [staff+'/'+uuid+'/transfer','staffTransfers',['POST'],'binary','none'],
 [sub+'/approval-output-pages','releasedPages',['GET'],'none','releasedPage'],
 [sub+'/approval-outputs/'+uuid+'/download','releasedPages',['GET'],'none','none'],
 [app+'/'+uuid+'/multipart','multipart',['POST'],'empty','none'],
 [app+'/'+uuid+'/multipart/'+uuid+'/(?:status|finish|commit)','multipart',['POST'],'empty','none'],
 [app+'/'+uuid+'/multipart/'+uuid+'/part','multipart',['POST'],'binary','none'],
 [staff+'/'+uuid+'/multipart','staffMultipart',['POST'],'empty','none'],
 [staff+'/'+uuid+'/multipart/'+uuid+'/(?:status|finish|commit)','staffMultipart',['POST'],'empty','none'],
 [staff+'/'+uuid+'/multipart/'+uuid+'/part','staffMultipart',['POST'],'binary','none']
];
const routes=definitions.map(([path,feature,methods,framing,query])=>({pattern:new RegExp('^'+path+'$'),feature,methods,framing,query}));
export function storageRoute(path:string):StorageRoute|undefined{
 const r=routes.find(r=>r.pattern.test(path));return r&&{feature:r.feature,methods:[...r.methods],framing:r.framing,query:r.query};
}
// Deliberately exclude legacy unbounded submitted/output lists and output
// management. Their replacement page paths and capability predicates are
// reviewed separately before registration. No generic storage or cleanup route.
