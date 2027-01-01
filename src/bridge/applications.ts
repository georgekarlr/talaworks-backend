import {commitNative,confirm,resume,selectIntent,type NativeTransactions,type Intent} from './recovery.ts';
import {allows,BridgeError,conflict,deny,digest,exact,invalid,object,one,uuid,
  type Database,type Delegation,type Role} from './policy.ts';

type Document={attachmentId:string;slotId:string;label:string;bytes:number;mime:string;available:boolean};
type Field={id:string;kind:string;label:string;help:string;required:boolean;choices:{id:string;label:string}[];
  value?:string|string[];requirement?:{slotId:string;label:string;minFiles:number;maxFiles:number|null;
    maxBytes:number|null;allowedMimeTypes:string[]}};
export type View={
  organizationId:string;groupId:string;submissionId:string;audience:Role;revision:number;ruleVersion:number;
  receiptId:string|null;state:string;decision:string|null;corrections:number;correction?:string;
  actions:string[];screen:string;steps:{id:string;stage:string;title:string;instructions:string;fields:Field[]}[];
  messages:{id:string;kind:string;text:string;time:string}[];
  assignment?:{handler:string|null;sequence:number;groupRevision:number;targets:string[]};
  output?:{draftId:string;revision:number;items:{reservationId:string;slotId:string;label:string;bytes:number;mime:string}[]};
  release?:{releaseId:string|null;acknowledgedAt:string|null;documents:Document[]};
  continuation?:{connectionId:string;version:number;required:boolean;target:string;state:string;childId?:string|null};
};
// A native lifecycle is created with a server-resolved session for this principal.
// Its strict command schema and task/seat checks still run on every execution.
export type NativeLifecycle={
  open(id:string,signal:AbortSignal):Promise<View>;
  prepare(view:View,command:unknown,options:{requestId:string;beforeWrite:()=>Promise<void>}):{
    run(signal:AbortSignal):Promise<View>
  };
  download(view:View,attachmentId:string,signal:AbortSignal):Promise<Blob>;
};
export type ResolveNative=(principalId:string,scope:{organizationId:string;groupId:string},
  role:Role,signal:AbortSignal)=>Promise<NativeLifecycle>;

const commands=['advance','submit','resubmit','continue','decline','acknowledge','message','start_review',
  'request_correction','handover','approve','approve_release','reject','close'];
const fields=({id,kind,label,help,required,choices,value,requirement:r}:Field)=>({
  id,kind,label,help,required,choices:choices.map(({id,label})=>({id,label})),
  ...(r?{requirement:{slotId:r.slotId,label:r.label,minFiles:r.minFiles,maxFiles:r.maxFiles,
    maxBytes:r.maxBytes,allowedMimeTypes:r.allowedMimeTypes}}:kind==='document'?{}:{value})
});
export function project(d:Delegation,id:string,v:View){
  const {organizationId,groupId,role}=d.registration;
  if(!allows(d,'read')||v.organizationId!==organizationId||v.groupId!==groupId||v.submissionId!==id||
    v.audience!==role||!Number.isSafeInteger(v.revision)||v.revision<1||
    (v.state==='draft'?role!=='applicant'||v.receiptId!==null:!uuid(v.receiptId)))deny();
  const {revision,ruleVersion,state,decision,receiptId,screen,corrections,correction,assignment,release,output,continuation}=v;
  const actions=v.actions.filter(action=>commands.includes(action)&&allows(d,action));
  const view:View={organizationId,groupId,submissionId:id,audience:role,revision,ruleVersion,
    state,decision,receiptId,screen,corrections,correction,actions,
    steps:v.steps.map(({id,stage,title,instructions,fields:items})=>({id,stage,title,instructions,fields:items.map(fields)})),
    messages:allows(d,'messages')?v.messages.filter(m=>['applicant','staff','correction','corrected'].includes(m.kind))
      .map(({id,kind,text,time})=>({id,kind,text,time})):[]};
  if(role==='staff'){
    if(assignment&&allows(d,'handover'))view.assignment={handler:assignment.handler,sequence:assignment.sequence,
      groupRevision:assignment.groupRevision,targets:actions.includes('handover')?assignment.targets:[]};
    if(output&&actions.includes('approve_release'))view.output={draftId:output.draftId,revision:output.revision,
      items:output.items.map(({reservationId,slotId,label,bytes,mime})=>({reservationId,slotId,label,bytes,mime}))};
  }
  if(role==='applicant'&&release&&decision==='approved'&&allows(d,'results')){
    view.release={releaseId:release.releaseId,acknowledgedAt:release.acknowledgedAt,
      documents:release.documents.filter(doc=>doc.available).map(({attachmentId,slotId,label,bytes,mime,available})=>
        ({attachmentId,slotId,label,bytes,mime,available}))};
  }
  if(role==='applicant'&&continuation&&(allows(d,'continue')||allows(d,'decline'))){
    const {connectionId,version,required,target,state,childId}=continuation;
    view.continuation={connectionId,version,required,target,state,childId};
  }
  // The validator also covers assignment and output changes without a case revision bump.
  return {validator:digest(JSON.stringify([d.grantId,view,assignment?.sequence,assignment?.groupRevision,output?.revision])),view};
}
export async function openCase(d:Delegation,id:string,resolve:ResolveNative,signal:AbortSignal){
  const {organizationId,groupId,role}=d.registration;
  const native=await resolve(d.principalId,{organizationId,groupId},role,signal);
  const original=await native.open(id,signal);
  return {native,original,record:project(d,id,original)};
}

type Session={db:Database;atomic?:NativeTransactions;d:Delegation;now:()=>number;recheck:()=>Promise<void>;signal:AbortSignal;reload:()=>ReturnType<typeof openCase>};
function canonical(value:unknown):string{
  if(Array.isArray(value))return '['+value.map(canonical).join(',')+']';
  if(object(value))return '{'+Object.keys(value).sort().map(k=>JSON.stringify(k)+':'+canonical(value[k])).join(',')+'}';
  return JSON.stringify(value);
}

export async function execute(session:Session,opened:Awaited<ReturnType<typeof openCase>>,key:string|null,input:unknown){
  const {db,d,now,recheck,signal}=session;
  const {original}=opened;
  const id=original.submissionId;
  if(!uuid(key)||!exact(input,['validator','command'])||typeof input.validator!=='string'||
     !/^[a-f0-9]{64}$/.test(input.validator)||!object(input.command)||typeof input.command.action!=='string')invalid();
  const action=input.command.action;
  if(!commands.includes(action)||!allows(d,action))deny();
  const identity=[d.registration.integrationId,d.principalId,key];
  const fingerprint=digest(canonical([id,d.grantId,input]));
  const find=()=>one<Intent>(db,'SELECT '+selectIntent+` FROM talabridge.commands
    WHERE client=$1 AND principal=$2 AND intent=$3`,identity);
  const {atomic}=session;
  const latest=async(entry:Intent)=>{
    const fresh=(await session.reload()).record;
    if(entry.receipt&&fresh.view.receiptId!==entry.receipt)conflict();
    return fresh;
  };
  const prepare=(current:typeof opened)=>{
    if(input.validator!==current.record.validator)conflict();
    if(!current.record.view.actions.includes(action))deny();
    return current.native.prepare(current.original,input.command,{requestId:key,beforeWrite:recheck});
  };
  let entry=await find();
  if(entry&&entry.fingerprint!==fingerprint)conflict();
  if(entry?.completed_at)return latest(entry);
  if(entry&&(!entry.native_atomic||!atomic))throw new BridgeError(503,'unconfirmed');
  if(entry&&atomic&&await resume(db,atomic.database,entry,now))return latest(await find());
  const operation=prepare(opened);
  await recheck();
  if(!entry){
    const won=await one<Intent>(db,`INSERT INTO talabridge.commands
      (client,principal,intent,fingerprint,application,action,started_at,grant_id,native_atomic)
      VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) ON CONFLICT DO NOTHING RETURNING `+selectIntent,
      [...identity,fingerprint,id,action,now(),d.grantId,!!atomic]);
    if(!won){
      entry=await find();
      if(!entry||entry.fingerprint!==fingerprint)conflict();
      if(entry.completed_at)return latest(entry);
      if(!entry.native_atomic||!atomic)throw new BridgeError(503,'unconfirmed');
    }else entry=won;
  }
  if(atomic){
    const result=await commitNative(atomic,entry,async resolve=>{
      await recheck();
      const current=await openCase(d,id,resolve,signal);
      const next=await prepare(current).run(signal);
      project(d,id,next);
      await recheck();
      return next;
    });
    await confirm(db,entry,result,now());
    return latest(await find());
  }
  // A remote HTTP mutation without a transaction witness stays blocked on ambiguity.
  const next=await operation.run(signal);
  const updated=project(d,id,next);
  await confirm(db,entry,{receipt:next.receiptId,revision:next.revision},now());
  return updated;
}
