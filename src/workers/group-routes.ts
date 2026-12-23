// Exact C3 routes; all route admission and runtime capability discovery use
// the same hierarchical review flags. No legacy /groups or arbitrary RPC proxy.
const uuid='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';
const root='^/api/v1/organizations/'+uuid+'/group-directory';
const list=new RegExp(root+'$'),detail=new RegExp(root+'/'+uuid+'$'),command=new RegExp(root+'/'+uuid+'/commands$'),intake=new RegExp(root+'/'+uuid+'/intake-settings$');
const readWrite=['GET','POST'] as const,read=['GET'] as const,write=['POST'] as const;
export function groupRoute(path:string):{feature:'directory'|'intake';methods:readonly string[]}|undefined{
 if(list.test(path))return {feature:'directory',methods:readWrite};
 if(detail.test(path))return {feature:'directory',methods:read};
 if(command.test(path))return {feature:'directory',methods:write};
 if(intake.test(path))return {feature:'intake',methods:readWrite};
 return undefined;
}
export function groupReview(env:Record<string,unknown>){
 const directory=env.TALAWORKS_WORKER_ORGANIZATION_REVIEWED==='true'&&env.TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED==='true';
 return {directory,intake:directory&&env.TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED==='true'};
}
