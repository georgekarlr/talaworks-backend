// Exact C2 routes backed by the existing authenticated Supabase RPCs.
// No generic dynamic proxy and no percent-encoded or non-UUID path IDs.
const uuid='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';
const detail=new RegExp('^/api/v1/organizations/'+uuid+'$');
const payment=new RegExp('^/api/v1/organizations/'+uuid+'/annual-payment$');
const review=new RegExp('^/api/v1/organizations/'+uuid+'/annual-review$');
const organizationWrite=new RegExp('^/api/v1/organizations/'+uuid+'/(?:invitations|seat-priority|annual-checkout)$');
const accept=new RegExp('^/api/v1/invitations/'+uuid+'/accept$');
const revoke=new RegExp('^/api/v1/organizations/'+uuid+'/members/'+uuid+'$');
const read=['GET'] as const,write=['POST'] as const,remove=['DELETE'] as const,readWrite=['GET','POST'] as const;
export function organizationMethods(path:string):readonly string[]|undefined{
 if(path==='/api/v1/pricing/annual'||payment.test(path))return read;
 if(path==='/api/v1/organizations'||review.test(path))return readWrite;
 if(path==='/api/v1/invitations'||detail.test(path))return read;
 if(organizationWrite.test(path)||accept.test(path))return write;
 if(revoke.test(path))return remove;
 return undefined;
}
