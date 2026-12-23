// D2 planning uses only existing caller-authorized Supabase RPCs.
// Planning does not enable binary transfer, file lifecycle, or downloads.
import {dataReview} from './data-routes.ts';
const uuid='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';
const root='^/api/v1/organizations/'+uuid+'/group-directory/'+uuid;
const plan=new RegExp(root+'/attachment-plan$'),publish=new RegExp(root+'/publish-attachment-rules$');
const readWrite=['GET','POST'] as const,write=['POST'] as const;
export function attachmentPlanningMethods(path:string):readonly string[]|undefined{
 if(plan.test(path))return readWrite;
 if(publish.test(path))return write;
 return undefined;
}
export function attachmentPlanningReviewed(env:Record<string,unknown>):boolean{
 return dataReview(env).processing&&env.TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED==='true';
}
