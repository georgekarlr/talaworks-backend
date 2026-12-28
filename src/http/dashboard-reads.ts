import {ApiError, type OnlineGateway} from './gateway.ts';

type Fields = Record<string, unknown>;
const uuid = (value: unknown) => typeof value === 'string' &&
  /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(value);
const object = (value: unknown): value is Fields =>
  !!value && typeof value === 'object' && !Array.isArray(value);
const select = (row: Fields, fields: string) => Object.fromEntries(
  fields.split(' ').filter(key => Object.hasOwn(row,key)).map(key => [key,row[key]]));
function invalid(): never { throw new ApiError(400,'INVALID_REQUEST'); }
function unavailable(): never { throw new ApiError(503,'SERVICE_UNAVAILABLE'); }
function allowed(row: Fields, keys: string) {
  const names = new Set(keys.split(' '));
  if (Object.keys(row).some(key => !names.has(key))) invalid();
}

const revision = (n:unknown) => typeof n==='number' && Number.isSafeInteger(n) && n>=0 && n<=2147483647;
const noticeKey = (s:unknown) => typeof s==='string' && /^[0-9a-f]{64}$/.test(s);
const categories = new Set(['applications','messages','files','decisions','assignments']);
const topics = new Set(['staff.applications','staff.assignments','staff.messages','staff.files',
  'applicant.applications','applicant.messages','applicant.decisions','applicant.files']);

function inboxFields(input: Fields, writes:boolean) {
  const common='action audience page filter mailPrefs includeAuthors includeApplicant';
  if (input.action==='count' || input.action==='list') return allowed(input,common);
  if (!writes) invalid();
  if (input.action==='read' && noticeKey(input.id)) return allowed(input,common+' id');
  if (input.action==='read_all' && noticeKey(input.stamp)) return allowed(input,common+' stamp');
  // Saving choices never dispatches mail. An omitted array leaves existing choices intact.
  if (input.action==='settings' && Array.isArray(input.muted) && input.muted.length<=5 &&
      input.muted.every(value=>typeof value==='string' && categories.has(value))) {
    if ('email' in input && (!Array.isArray(input.email) || input.email.length>8 ||
        !input.email.every(value=>typeof value==='string' && topics.has(value)))) invalid();
    return allowed(input,common+' muted email');
  }
  invalid();
}

async function inbox(input: Fields, gateway: Pick<OnlineGateway,'rpc'>, token: string, writes:boolean, delivery:boolean) {
  inboxFields(input,writes);
  const {includeAuthors,includeApplicant,...command} = input;
  const audience = input.audience;
  if (!object(audience)) invalid();
  if (audience.role==='staff' && uuid(audience.organizationId)) {
    allowed(audience,'role organizationId assignmentAlerts');
    if ('assignmentAlerts' in audience && audience.assignmentAlerts!==true) invalid();
  } else if (audience.role==='applicant') allowed(audience,'role');
  else invalid();
  if (Array.isArray(input.email) && input.email.some(k=>!k.startsWith(audience.role+'.'))) invalid();

  const result:unknown = await gateway.rpc('tw_action_center_v1',token,{p_input:command});
  if (!object(result) || !Number.isSafeInteger(result.unread) || result.newCount!==result.unread ||
      !Array.isArray(result.items) || result.items.length>20) unavailable();
  const items = result.items.map((item:unknown) => {
    if (!object(item) || item.audience!==audience.role ||
       (audience.role==='staff' && item.organizationId!==audience.organizationId)) unavailable();
    const row = select(item,'id organizationId groupId submissionId kind time audience group stage reference action expires unread');
    if (includeApplicant===true && item.audience==='staff' && typeof item.applicant==='string') row.applicant=item.applicant;
    if (includeAuthors===true && object(item.staff) && object(item.staff.person)) {
      const p = item.staff.person;
      if (p.kind==='staff' && typeof p.name==='string') {
        const person=select(p,'kind name mine');
        if (object(p.details)) person.details=select(p.details,'position department employeeId email role');
        row.staff={relation:item.staff.relation,person};
      }
    }
    return row;
  });
  const out=select(result,'unread all pending newCount matched matchingUnread page stamp muted');
  if (input.mailPrefs===true) {
    if (!Array.isArray(result.email) || result.email.some((k:unknown) =>
      typeof k!=='string' || !k.startsWith(audience.role+'.'))) unavailable();
    out.email=result.email;
    // Only the independent dispatcher verifies SMTP, never an interactive request.
    out.mailReady=writes && delivery && result.mailReady===true;
  }
  return {...out,items};
}

function assignment(input:Fields, keys:string) {
  allowed(input,keys+'expectedActor submissionId groupRevision caseRevision sequence handler confirm reason');
  if (input.confirm!==true || !uuid(input.expectedActor) || !uuid(input.submissionId) ||
      !uuid(input.handler) || !revision(input.groupRevision) || !revision(input.caseRevision) ||
      !revision(input.sequence)) invalid();
  if (input.reason!==undefined && (typeof input.reason!=='string' || [...input.reason].length>300)) invalid();
  if (input.sequence!==0 && (typeof input.reason!=='string' || !input.reason.trim())) invalid();
}

export async function dashboardCommand(path:string, input:Fields, gateway:Pick<OnlineGateway,'rpc'>, token:string, writes:boolean, delivery=false) {
  if (path==='/api/v1/action-center') return inbox(input,gateway,token,writes,delivery);
  const {action,organizationId,groupId}=input;
  if (path!=='/api/v1/group-dashboard' || !uuid(organizationId) || !uuid(groupId)) invalid();
  const keys='action organizationId groupId ';
  const detail=action==='queue' && 'submissionId' in input;
  if (action==='assign' && writes) {
    assignment(input,keys);
  } else if (action==='queue') {
    if (detail) {
      if (!writes || !uuid(input.submissionId)) invalid();
      allowed(input,keys+'expectedActor submissionId');
    } else allowed(input,keys+'expectedActor page bucket stage lane order search handler balance pendingOnly');
    if (!uuid(input.expectedActor)) invalid();
  } else {
    if (action!=='agenda' && action!=='analytics') invalid();
    allowed(input,keys+(action==='agenda'?'groupRevision day':'groupRevision start end'));
    if (!Number.isSafeInteger(input.groupRevision)) invalid();
  }
  const row:unknown=await gateway.rpc('tw_group_dashboard_v1',token,{p_input:input});
  if (!object(row) || row.action!==action || row.organizationId!==organizationId ||
    row.groupId!==groupId || !Number.isSafeInteger(row.revision)) unavailable();
  const base=select(row,'organizationId groupId revision action');
  if (action==='assign') {
    if (row.revision!==input.groupRevision) unavailable();
    return base;
  }
  if (action==='queue') {
    if (row.self!==input.expectedActor || row.page!==(input.page??0) ||
      !['Owner','Manager','Approver','Processor','Viewer'].some(r=>row.role===r) ||
      !Array.isArray(row.cases) || row.cases.length>20 ||
      row.cases.some((r:unknown)=>!object(r)||!uuid(r.id)||typeof r.mine!=='boolean'||
        typeof r.readOnly!=='boolean'||((r.mine||row.role==='Viewer')&&!r.readOnly))) unavailable();
    if (detail) {
      if (row.cases.length!==1 || row.cases[0].id!==input.submissionId) unavailable();
      const task=row.cases[0];
      const processable=!task.mine && !task.readOnly && row.role!=='Viewer';
      const open=task.state==='received'||task.state==='in_review';
      return {...base,...select(row,'page minutes role version matched counts cases self'),loads:[],
        history:processable?row.history:[], candidates:processable&&open?row.candidates:[]};
    }
    const manage=row.role==='Owner'||row.role==='Manager';
    return {...base,...select(row,'page minutes role version matched counts cases self'),
      ...(manage?select(row,'loads workload'):{loads:[]}),
      ...(row.role==='Owner'?select(row,'fields titleField targets'):{})};
  }
  if (row.revision!==input.groupRevision) unavailable();
  if (action==='agenda') {
    if (row.day!==input.day || !Array.isArray(row.entries)) unavailable();
    return {...base,day:row.day,entries:row.entries};
  }
  const report=row.report;
  if (!object(report) || report.start!==input.start || report.end!==input.end ||
      (report.scope!=='group' && report.scope!=='personal')) unavailable();
  return {...base,report:select(report,'scope today start end summary staff stages daily')};
}
