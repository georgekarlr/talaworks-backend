// Exact D1 data-only operations. Attachments and other legacy endpoints stay off.
import {groupReview} from './group-routes.ts';
const uuid='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';
const org='/api/v1/organizations/'+uuid,group=org+'/group-directory/'+uuid;
const intake='/api/v1/data-intake/'+uuid+'/'+uuid,mine='/api/v1/data-submissions',received=org+'/data-received',staff=received+'/'+uuid+'/'+uuid;
type Feature='data'|'processing'|'receivedPages'|'applicantPages'|'repeatStatus'|'receiptLookup'|'staffReceiptLookup';
type Route={feature:Feature;methods:readonly string[]};
const definitions:readonly [string,Feature,readonly string[]][]=[
 [group+'/publish-rules','data',['POST']],
 [intake+'/form','data',['GET']],
 [intake+'/drafts','data',['POST']],
 [mine,'data',['GET']],
 ['/api/v1/data-receipt-lookup','receiptLookup',['POST']],
 [org+'/data-receipt-lookup','staffReceiptLookup',['POST']],
 ['/api/v1/data-submission-pages(?:/'+uuid+')?','applicantPages',['GET']],
 [intake+'/my-activity','applicantPages',['GET']],
 [intake+'/my-repeat-status','repeatStatus',['GET']],
 [mine+'/'+uuid,'data',['GET']],
 [mine+'/'+uuid+'/commands','data',['POST']],
 [group+'/intake-control','processing',['GET','POST']],
 [received,'processing',['GET']],
 [received+'-pages(?:/'+uuid+')?','receivedPages',['GET']],
 [staff,'processing',['GET']],
 [staff+'/commands','processing',['POST']],
 [mine+'/'+uuid+'/history','processing',['GET']],
];
const routes=definitions.map(([path,feature,methods])=>({pattern:new RegExp('^'+path+'$'),feature,methods}));
export function dataRoute(path:string):Route|undefined{
 const route=routes.find(r=>r.pattern.test(path));return route&&{feature:route.feature,methods:route.methods};
}
export function dataReview(env:Record<string,unknown>){
 const data=groupReview(env).intake&&env.TALAWORKS_WORKER_DATA_INTAKE_REVIEWED==='true';
 const processing=data&&env.TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED==='true';
 const reviewed=env.TALAWORKS_WORKER_API_REVIEWED==='true';
 const applicantPages=data&&reviewed&&env.TALAWORKS_WORKER_APPLICANT_PAGES_REVIEWED==='true';
 const receiptLookup=data&&reviewed&&env.TALAWORKS_WORKER_RECEIPT_LOOKUP_REVIEWED==='true';
 return {data,processing,applicantPages,receiptLookup,staffReceiptLookup:receiptLookup&&processing,
  repeatStatus:applicantPages&&processing&&env.TALAWORKS_WORKER_REPEAT_STATUS_REVIEWED==='true',
  receivedPages:processing&&reviewed&&env.TALAWORKS_WORKER_RECEIVED_PAGES_REVIEWED==='true'};
}
