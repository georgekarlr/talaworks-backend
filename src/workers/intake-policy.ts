import {normalizeIdentityPost} from './json-request.ts';

import {mailConfig,type MailSettings} from './notification-config.ts';
type Env=MailSettings&{
 TALAWORKS_WORKER_DATA_INTAKE_REVIEWED?:string; TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED?:string;
 FRONTEND_ORIGIN:string;SUPABASE_URL:string;SUPABASE_PUBLISHABLE_KEY:string;
 TALAWORKS_WORKER_API_REVIEWED:string; TALAWORKS_WORKER_PUBLIC_API_REVIEWED:string;
 TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:string;TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:string;
 TALAWORKS_AUTH_RATE_LIMITER:{limit:(arg:{key:string})=>Promise<{success:boolean}>};
};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
// A scoped inbox must never forward a partial page or counts for a different workspace.
function matchesWorkspace(audience:unknown,items:unknown[]){
 if(!audience||typeof audience!=='object')return true; // Legacy role strings use the RPC's combined feed.
 const {role,organizationId}=audience as Record<string,unknown>;
 if(role!=='applicant'&&(role!=='staff'||typeof organizationId!=='string'||!uuid.test(organizationId)))return false;
 return items.every(item=>{
  if(!item||typeof item!=='object')return false;
  const notice=item as Record<string,unknown>;
  return notice.audience===role&&(role!=='staff'||notice.organizationId===organizationId);
 });
}

function receiptIdentity(value:unknown){
 if(!value||typeof value!=='object')return;
 const {position,department,employeeId,email,role}=value as Record<string,unknown>;
 return {position,department,employeeId,email,role};
}

function receiptAuthor(value:unknown){
 if(!value||typeof value!=='object')return;
 const {kind,name,mine,details}=value as Record<string,unknown>;
 if(kind==='system')return {kind};
 if(kind==='staff'&&typeof name==='string')return {kind,name,mine,details:receiptIdentity(details)};
}

export async function intakePolicy(request:Request,env:Env,http=fetch){
 const url=new URL(request.url),origin=request.headers.get('origin');
 const dashboard=url.pathname==='/api/v1/group-dashboard';
 const center=url.pathname==='/api/v1/action-center';
 const activity=url.pathname==='/api/v1/case-activity';
 const outcome=url.pathname==='/api/v1/connected-outcomes';
 const runtime=url.pathname==='/api/v1/form-runtime';
 const design=url.pathname==='/api/v1/form-design';
 const headers=new Headers({'cache-control':'no-store','vary':'Origin','x-content-type-options':'nosniff'});
 const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
 const unavailable=()=>error(503,'SERVICE_UNAVAILABLE');
 if(!origin||origin!==env.FRONTEND_ORIGIN||url.search||url.origin!=='https://talaworks-api.ceintelly.com'
    ||(!center&&!dashboard&&!activity&&!outcome&&!runtime&&!design&&url.pathname!=='/api/v1/intake-policy'))return error(403,'ACCESS_DENIED');
 headers.set('access-control-allow-origin',origin);
 if([env.TALAWORKS_WORKER_API_REVIEWED,env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED,
    env.TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED,env.TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED].some(v=>v!=='true'))return unavailable();
 if((center||dashboard||activity||runtime||outcome)&&(env.TALAWORKS_WORKER_DATA_INTAKE_REVIEWED!=='true'||env.TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED!=='true'))return unavailable();
 if(request.method==='OPTIONS'&&request.headers.get('access-control-request-method')==='POST'){
  headers.set('access-control-allow-methods','POST');
  headers.set('access-control-allow-headers','authorization,content-type,x-talaworks-contract');
  return new Response(null,{status:204,headers});
 }
 if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
 const bearer=request.headers.get('authorization');
 if(!bearer||!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(bearer))return error(401,'SIGN_IN_REQUIRED');
 if(request.headers.get('x-talaworks-contract')!=='2026-11-30.v1')return error(400,'INVALID_REQUEST');
 try{
  const ip=request.headers.get('cf-connecting-ip');
  if(!ip||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL)||
     !env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_'))return unavailable();
  if(!(await env.TALAWORKS_AUTH_RATE_LIMITER.limit({key:'intake-policy:'+ip})).success)return error(429,'TRY_AGAIN_LATER');
  const normalized=await normalizeIdentityPost(request);
  if('status' in normalized)return error(normalized.status,normalized.code);
  const input=await normalized.request.json().catch(()=>null);
  if(!input||(!center&&(!uuid.test(input.organizationId)||!uuid.test(input.groupId))))return error(400,'INVALID_REQUEST');
  if(center){
   if(!['count','list','read','read_all','settings'].includes(input.action)||
      Object.keys(input).some(k=>!['action','audience','filter','page','stamp','id','muted','mailPrefs','email','includeAuthors','includeApplicant'].includes(k)))return error(400,'INVALID_REQUEST');
  }else if(dashboard){
   if('expectedActor' in input&&(!['queue','assign'].includes(input.action)||
      typeof input.expectedActor!=='string'||!uuid.test(input.expectedActor)))return error(400,'INVALID_REQUEST');
   if(input.action==='queue'&&'submissionId' in input&&
      (typeof input.submissionId!=='string'||!uuid.test(input.submissionId)))return error(400,'INVALID_REQUEST');
   if(!['read','publish','storage','assign','takeover','stage_access','queue','queue_title','deadlines','routing','cover','end_cover','balance','analytics','agenda','appointment_rule'].includes(input.action)||
      (input.action!=='queue'&&!Number.isSafeInteger(input.groupRevision))||
      (!['read','queue','analytics','agenda'].includes(input.action)&&input.confirm!==true))return error(400,'INVALID_REQUEST');
  }else if(activity){
   if('includeOutputPolicy' in input&&(input.includeOutputPolicy!==true||input.timeline!=='staff'||input.action==='continue'))return error(400,'INVALID_REQUEST');
   if(!uuid.test(input.submissionId)||!['read','send','continue','appointment'].includes(input.action)||
    (input.action!=='read'&&(!Number.isSafeInteger(input.expectedRevision)||!uuid.test(input.requestId)))||
    (['continue','appointment'].includes(input.action)&&input.confirm!==true))return error(400,'INVALID_REQUEST');
  }else if(outcome){
   const actions=['links','accept','revoke','inspect','start','decline'];
   if(!actions.includes(input.action)||(['inspect','start','decline'].includes(input.action)&&!uuid.test(input.submissionId))||
     (!['links','inspect'].includes(input.action)&&(input.confirm!==true||!Number.isSafeInteger(input.expectedRevision))))
     return error(400,'INVALID_REQUEST');
  }else if(runtime){
   if(!uuid.test(input.submissionId)||!Number.isSafeInteger(input.expectedRevision)||input.expectedRevision<1||
      !['read','save','advance','request','correct'].includes(input.action))return error(400,'INVALID_REQUEST');
  }else if(!['read','save'].includes(input.action)
    ||(input.action==='save'&&(!Number.isSafeInteger(input.expectedRevision)||!(design?input.definition:input.policy))))return error(400,'INVALID_REQUEST');
  if(design&&!Number.isSafeInteger(input.groupRevision))return error(400,'INVALID_REQUEST');
  // Limit staff details to clients that understand the extended responses.
  const showAssignments=activity&&input.includeAssignees===true;
  const showProfiles=showAssignments&&input.includeStaffProfiles===true;
  const showAuthors=(activity||center)&&input.includeAuthors===true;
  const showApplicant=center&&input.includeApplicant===true;
  if(center)delete input.includeApplicant;
  if(activity||center)delete input.includeAuthors;
  if(activity){delete input.includeAssignees;delete input.includeStaffProfiles;}
  const rpc=center?'tw_action_center_v1':dashboard?'tw_group_dashboard_v1':activity?'tw_case_activity_v1':outcome?'tw_connected_outcomes_v1':runtime?'tw_form_runtime_v1':design?'tw_form_design_v1':'tw_intake_policy_v1';
  const r=await http(env.SUPABASE_URL+'/rest/v1/rpc/'+rpc,{
   method:'POST',redirect:'manual',cache:'no-store',signal:AbortSignal.timeout(10000),
   headers:{authorization:bearer,apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json'},
   body:JSON.stringify({p_input:input})
  });
  // Never forward the caller's credentials to a redirect destination.
  if(r.status>=300&&r.status<400){
   await r.body?.cancel().catch(()=>{});
   return unavailable();
  }
  const result=await r.json().catch(()=>null);
  if(!r.ok){
   if(r.status===401)return error(401,'SIGN_IN_REQUIRED');
   if(r.status===403||result?.code==='42501')return error(403,'ACCESS_DENIED');
   if(['40001','23505','23514'].includes(result?.code))return error(409,'CONFLICT_REFRESH_AND_RETRY');
   if(/^22/.test(result?.code))return error(400,'INVALID_REQUEST');
   return unavailable();
  }
  if(center){
   if(!Number.isSafeInteger(result?.unread)||!Array.isArray(result.items)||result.items.length>20||
      !matchesWorkspace(input.audience,result.items))return unavailable();
   const {unread,all,newCount,pending,matched,matchingUnread,page,stamp,muted,items}=result;
   const preferences=input.mailPrefs===true?{email:result.email,mailReady:result.mailReady===true&&!!mailConfig(env)}:{};
   return Response.json({...preferences,unread,all,newCount,pending,matched,matchingUnread,page,stamp,muted,items:items.map((x:Record<string,unknown>)=>{
    const {id,organizationId,groupId,submissionId,kind,time,audience,group,stage,reference,action,expires,unread}=x;
    const identity=showAuthors?x.staff as Record<string,unknown>|undefined:undefined;
    const person=receiptAuthor(identity?.person);
    const staff=person?.kind==='staff'?{relation:identity?.relation,person}:undefined;
    return {id,organizationId,groupId,submissionId,kind,time,audience,group,stage,reference,action,expires,unread,staff,
     applicant:showApplicant&&audience==='staff'&&typeof x.applicant==='string'?x.applicant:undefined};
   })},{headers});
  }
  if(result?.organizationId!==input.organizationId||result?.groupId!==input.groupId||(!dashboard&&!activity&&!outcome&&!runtime&&!design&&!result.policy)||
     !Number.isSafeInteger(result.revision))return unavailable();
  const {organizationId,groupId,revision,policy,received,serverTime,definition,groupRevision}=result;
  if(dashboard){
   if(result.action!==input.action||(input.action==='read'&&(revision!==input.groupRevision||
      !Array.isArray(result.cases)||result.cases.length>20)))return unavailable();
   if(input.action==='agenda'){
    const {action,entries,day}=result;
    if(!Array.isArray(entries)||day!==input.day||revision!==input.groupRevision)return unavailable();
    return Response.json({organizationId,groupId,revision,action,day,entries},{headers});
   }
   if(input.action==='analytics'){
    if(revision!==input.groupRevision||result.report?.start!==input.start||result.report?.end!==input.end||
       !['group','personal'].includes(result.report?.scope))return unavailable();
    const {scope,today,start,end,summary,staff,stages,daily}=result.report;
    return Response.json({organizationId,groupId,revision,action:'analytics',report:{scope,today,start,end,summary,staff,stages,daily}},{headers});
   }
   if(input.action==='queue'){
    const {action,page,minutes,role,version,matched,counts,loads,cases,fields,titleField,self,candidates,history}=result;
    const task=input.submissionId!==undefined;
    if(!Array.isArray(cases)||cases.length>20||page!==(input.page??0)||
       !['Owner','Manager','Processor','Approver','Viewer'].includes(role)||
       (input.expectedActor&&self!==input.expectedActor)||
       (task&&(cases.length!==1||cases[0]?.id!==input.submissionId||!uuid.test(self)))||
       cases.some(row=>!row||!uuid.test(row.id)||typeof row.mine!=='boolean'||typeof row.readOnly!=='boolean'||
         ((role==='Viewer'||row.mine)&&!row.readOnly)))return unavailable();
    // Task history contains internal handoff reasons. Keep it out of page
    // responses, read-only visits and the applicant's own staff view.
    const process=task&&!cases[0].readOnly&&!cases[0].mine&&role!=='Viewer';
    const manage=!task&&['Owner','Manager'].includes(role);
    return Response.json({organizationId,groupId,revision,action,page,minutes,role,version,matched,counts,cases,self,
      loads:manage?loads:[],
      ...(manage?{workload:result.workload}:{}),
      ...(manage&&role==='Owner'?{fields,titleField,targets:result.targets}:{}),
      ...(task?{history:process?history:[],candidates:process&&['received','in_review'].includes(cases[0].state)?candidates:[]}:{}),
    },{headers});
   }
   const {action,version,page,minutes,counts,cases,storage,draft,published,events,pending,audience}=result;
   return Response.json({organizationId,groupId,revision,action,version,page,minutes,counts,cases,storage,draft,published,events,pending,audience},{headers});
  }
  if(activity){
   const wantsPolicy=input.includeOutputPolicy===true&&input.timeline==='staff';
   if(wantsPolicy&&typeof result.hasApprovalFiles!=='boolean')return unavailable();
   const {submissionId,canSend,activeId,group,messages,visits,before,success,message,next,childId,childStatus,ready}=result;
   if(submissionId!==input.submissionId||!Array.isArray(messages)||messages.length>25||!Array.isArray(visits)||visits.length>24)return unavailable();
   return Response.json({organizationId,groupId,submissionId,revision,canSend,activeId,group,before,success,message,next,childId,childStatus,ready,
    ...(wantsPolicy?{hasApprovalFiles:result.hasApprovalFiles}:{}),
    ...(input.timeline && result.appointment ? {appointment:result.appointment}:{}),
    ...(input.timeline && result.deadline ? {deadline:result.deadline}:{}),
    ...(input.timeline && result.timeline ? {timeline:{
     earlier:result.timeline.earlier,later:result.timeline.later,
     items:result.timeline.items.map((entry:Record<string,unknown>)=>{
      if(entry.access==='none')return {access:'none'};
      const {access,id,receipt,group,version,application,stage,attempt,kind,title,time,state,events}=entry;
      const assigned=showAssignments&&state!=='draft'?entry.assignment as Record<string,unknown>|undefined:undefined;
      const assignment=assigned?.kind==='assigned'?{kind:'assigned',name:assigned.name,cover:assigned.cover,mine:assigned.mine,coverMine:assigned.coverMine,
       ...(showProfiles?{details:receiptIdentity(assigned.details),coverDetails:assigned.cover?receiptIdentity(assigned.coverDetails):undefined}:{})}:
       assigned?.kind==='information'||assigned?.kind==='unassigned'?{kind:assigned.kind}:undefined;
      return {access,id,receipt,group,version,application,stage,attempt,kind,title,time,state,assignment,
       events:Array.isArray(events)?events.map(({state,time,author})=>({state,time,author:showAuthors?receiptAuthor(author):undefined})):[]};
     })
    }}:{}),
    visits:visits.map(({id,group,title,state,time}:Record<string,unknown>)=>({id,group,title,state,time})),
    messages:messages.map(({id,submissionId,kind,own,text,time,author}:Record<string,unknown>)=>({id,submissionId,kind,own,text,time,
     author:showAuthors&&(kind==='staff'||kind==='correction')?receiptAuthor(author):undefined}))},{headers});
  }
  if(outcome){
   if(['links','accept','revoke'].includes(input.action)){
    if(!Array.isArray(result.links))return unavailable();
    return Response.json({organizationId,groupId,revision,version:result.version,links:result.links.map(({id,incoming,name,version,valid,available,expiresAt}:Record<string,unknown>)=>({id,incoming,name,version,valid,available,expiresAt}))},{headers});
   }
   const {submissionId,parentId,state,connectionId,target,version,required,childId,previousId}=result;
   if(submissionId!==input.submissionId||!['none','waiting','offered','declined','draft','submitted'].includes(state))return unavailable();
   return Response.json({organizationId,groupId,revision,submissionId,parentId,state,connectionId,target,version,required,childId,previousId},{headers});
  }
  if(runtime){
   const {submissionId,ruleVersion,progress,canRequest,corrections,superseded}=result;
   if(submissionId!==input.submissionId||revision!==input.expectedRevision+(input.action==='read'?0:1)||
     definition?.format!=='ordered-v1'||!progress||!Number.isSafeInteger(ruleVersion))return unavailable();
   return Response.json({organizationId,groupId,submissionId,ruleVersion,revision,definition,progress,canRequest,corrections,superseded},{headers});
  }
  if(design){
   if(groupRevision!==input.groupRevision||!(definition===null||definition?.format==='ordered-v1'))return unavailable();
   return Response.json({organizationId,groupId,groupRevision,revision,definition},{headers});
  }
  return Response.json({organizationId,groupId,revision,policy,received,serverTime},{headers});
 }catch{return unavailable();}
}
