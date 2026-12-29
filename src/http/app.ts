import type {OwnerHandler} from './owner-runtime.ts';
import {dashboardCommand} from './dashboard-reads.ts';
import {closureProfile} from './received-closure.ts';
import {projectOrganizationDetail} from './organization-detail.ts';
import {STANDARD_PRICING_CATALOG} from '../domain/standard-pricing-catalog.ts';
import {staffPageRequest,staffPageProjection,staffCommandInput,staffCommandReceipt} from './staff-output-page.ts';
import {parseOutputCommand} from '../storage/output-management-repository.ts';
import { createServer } from 'node:http';
import type { IncomingMessage, ServerResponse } from 'node:http';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import { ApiError } from './gateway.ts';
import type { OnlineConfig, OnlineGateway } from './gateway.ts';
import type { CredentialPurpose } from './credentials.ts';
import {createIdentityRuntime,type IdentityRuntime} from './identity-runtime.ts';
import { groupDirectoryInput } from './group-directory.ts';
import { intakeInput } from './group-intake.ts';
import { approvalPublicationInput,dataIntakeInput } from './data-intake.ts';
import {dataProcessingInput,acknowledgmentInput} from './data-processing.ts';
import {attachmentPlanInput,attachmentPublicationInput} from './attachment-plan.ts';
import {parseReleasedOutputPage} from '../storage/released-output-repository.ts';
import {draftPageRequest,draftPageProjection} from './draft-attachment-page.ts';
import {attachmentPageRequest,attachmentPageProjection} from './attachment-page.ts';
import {parseOutputReservation,parseOutputReceipt} from '../storage/output-transfer-repository.ts';
import {reserveInput,transferHeaders,type AttachmentService} from './attachment-service.ts';
import {revocationNote} from './member-revocation.ts';
import {createMultipartHttpHandler,multipartRoute,type MultipartServiceFactory} from './multipart.ts';

function json(res: ServerResponse, status: number, body: unknown) {
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' });
  res.end(JSON.stringify(body));
}
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function id(value: unknown): string {
  if (typeof value !== 'string' || !uuid.test(value)) throw new ApiError(400, 'INVALID_ID');
  return value;
}
function str(value: unknown, max: number, allowEmpty = false) {
  if (typeof value !== 'string' || value.length > max || (!allowEmpty && !value.trim())) throw new ApiError(400, 'INVALID_REQUEST');
  return value.trim();
}
async function body(req: IncomingMessage): Promise<Record<string, unknown>> {
  if (!(req.headers['content-type'] ?? '').toLowerCase().startsWith('application/json')) throw new ApiError(415, 'JSON_REQUIRED');
  let size = 0; const chunks: Buffer[] = [];
  for await (const chunk of req) {
    const b = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk); size += b.length;
    if (size > 16384) throw new ApiError(413, 'REQUEST_TOO_LARGE'); chunks.push(b);
  }
  try {
    const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error();
    return parsed;
  } catch { throw new ApiError(400, 'INVALID_JSON'); }
}
function bearer(req: IncomingMessage) {
  const header = req.headers.authorization ?? '';
  if (!/^Bearer [A-Za-z0-9._~-]{20,8192}$/.test(header)) throw new ApiError(401, 'SIGN_IN_REQUIRED');
  return header.slice(7);
}

/** Bounded process-local throttling supplements (does not replace) edge and provider rate limiting. */
function authThrottle() {
  const buckets = new Map<string,{count:number;until:number}>();
  return (key:string) => {
    const now=Date.now();
    for(const [k,v] of buckets) if(v.until<=now) buckets.delete(k);
    const old=buckets.get(key);
    if ((!old && buckets.size>=4096) || (old && old.count>=30)) throw new ApiError(429,'TRY_AGAIN_LATER');
    buckets.set(key,old?{...old,count:old.count+1}:{count:1,until:now+60000});
  };
}
// Only the annual Worker supplies a command. The base API has no provider implementation.
export type AnnualCommand=(gateway:OnlineGateway,token:string,organizationId:string,
 body:Record<string,unknown>,signal:AbortSignal)=>Promise<unknown>;

export function createApp(config?: OnlineConfig & {ownerFiles?:OwnerHandler;mailDeliveryConfigured?:boolean}, fetcher: typeof fetch = fetch, attachmentService?: AttachmentService, multipartFactory?: MultipartServiceFactory, identity:IdentityRuntime=createIdentityRuntime(config,fetcher),storageAdmission?:(req:IncomingMessage,token:string)=>VerifiedActor,annualBilling?:AnnualCommand) {
  const {gateway,credentials}=identity;
  const throttle=authThrottle();
  const multipartHandler=config?.multipartHttpEnabled===true&&multipartFactory?createMultipartHttpHandler(multipartFactory):undefined;
  const dataEnabled=config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true&&config?.dataIntakeEnabled===true;
  const receiptLookupEnabled=dataEnabled&&config?.receiptLookupEnabled===true;
  const applicantPagesEnabled=dataEnabled&&config?.applicantPagesEnabled===true;
  const repeatStatusEnabled=applicantPagesEnabled&&config?.dataProcessingEnabled===true&&config.repeatStatusEnabled===true;
  const receivedPagesEnabled=dataEnabled&&config?.dataProcessingEnabled===true&&config.receivedPagesEnabled===true;
  const filesEnabled=dataEnabled&&config?.dataProcessingEnabled===true&&config?.attachmentPlanningEnabled===true;
  // Use the same availability predicates for discovery and dispatch.
  const draftAttachmentPagesEnabled=()=>filesEnabled&&config?.draftAttachmentPagesEnabled===true&&!!attachmentService;
  const attachmentPagesEnabled=()=>filesEnabled&&config?.attachmentPagesEnabled===true&&typeof attachmentService?.download==='function';
  const staffOutputPagesEnabled=()=>filesEnabled&&typeof attachmentService?.staffOutputPage==='function'&&typeof attachmentService?.staffOutputCommand==='function';
  const staffOutputTransfersEnabled=()=>staffOutputPagesEnabled()&&typeof attachmentService?.reserveOutput==='function'&&typeof attachmentService?.transferOutput==='function';
  const attachmentMultipartEnabled=()=>filesEnabled&&typeof attachmentService?.fileLifecycle==='function'&&!!multipartHandler;
  const staffOutputMultipartEnabled=()=>attachmentMultipartEnabled()&&staffOutputTransfersEnabled()&&config?.staffMultipartHttpEnabled!==false;
  const outputManagementEnabled=()=>filesEnabled&&typeof attachmentService?.outputManagement==='function';
  const outputPagesEnabled=()=>filesEnabled&&typeof attachmentService?.outputPage==='function'&&typeof attachmentService?.outputDownload==='function';
  const outputDownloadsEnabled=()=>filesEnabled&&typeof attachmentService?.outputList==='function'&&typeof attachmentService?.outputDownload==='function';
  const approvalRulesEnabled=()=>config?.approvalRulePublicationEnabled===true&&
    (outputManagementEnabled()||staffOutputPagesEnabled())&&(outputDownloadsEnabled()||outputPagesEnabled());
  const server=createServer(async (req,res)=>{
    let multipartRequest=false;
    try {
      const parsed=new URL(req.url ?? '/','http://localhost');
      const path=parsed.pathname,method=req.method ?? 'GET',origin=req.headers.origin;
      multipartRequest=multipartRoute(path)!==null;
      if(origin && config?.allowedOrigin===origin) {
        res.setHeader('access-control-allow-origin',origin);
        res.setHeader('vary','Origin');
        res.setHeader('access-control-allow-headers','authorization, content-type, x-talaworks-contract, x-talaworks-session-renewal, x-talaworks-draft-revision, x-talaworks-case-revision, x-talaworks-part-number, x-talaworks-part-offset');
        res.setHeader('access-control-allow-methods','GET, POST, DELETE, OPTIONS');
      }
      if(origin && origin!==config?.allowedOrigin) throw new ApiError(403,'ACCESS_DENIED');
      if(method==='OPTIONS') return json(res,origin?204:403,{});
      if(path==='/health'||path==='/api/v1/health'||path==='/ready') {
        if(method!=='GET') throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(path==='/ready') {
          const ready=Boolean(credentials && gateway && await gateway.ready().catch(()=>false));
          return json(res,ready?200:503,{status:ready?'ready':'not_ready'});
        }
        return json(res,200,{status:'ok',service:'talaworks-backend',phase:'c2-identity'});
      }
      if(!path.startsWith('/api/v1/')) throw new ApiError(404,'NOT_FOUND');
      // Public, immutable list prices only; never account data, payment or entitlement.
      if (path === '/api/v1/pricing/standard') {
        if (method !== 'GET') throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if (req.url !== path || req.headers.authorization !== undefined || req.headers.cookie !== undefined ||
            req.headers['transfer-encoding'] !== undefined || (req.headers['content-length'] ?? '0') !== '0') {
          throw new ApiError(400,'INVALID_REQUEST');
        }
        return json(res,200,STANDARD_PRICING_CATALOG);
      }
      // Reserved review route remains closed: no auth, SQL, or billing dispatch.
      if(path==='/api/v1/billing/review') {
        if(!req.complete)res.setHeader('connection','close');
        throw new ApiError(503,'SERVICE_UNAVAILABLE');
      }
      if(!gateway) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      if(path==='/api/v1/auth/options' && method==='GET') return json(res,200,{registrationAvailable:Boolean(credentials && config?.registrationEnabled),...(credentials&&config?.deviceSessionsEnabled===true?{deviceSessionsAvailable:true}:{}),...(credentials&&config?.recoveryEnabled===true?{recoveryAvailable:true}:{})});
      if(path==='/api/v1/auth/refresh') {
        if(method!=='POST') throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(!credentials || config?.renewalEnabled!==true) throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(req.headers['x-talaworks-session-renewal']!=='1') throw new ApiError(400,'INVALID_REQUEST');
        throttle(req.socket.remoteAddress ?? 'unknown');
        const token=bearer(req);
        const b=await body(req);
        if(Object.keys(b).join(',')!=='refreshToken') throw new ApiError(400,'INVALID_REQUEST');
        return json(res,200,await gateway.refresh(token,b.refreshToken));
      }
      const purpose = ({'/api/v1/auth/sign-in':'sign-in','/api/v1/auth/register':'register','/api/v1/auth/verify-email':'verify-email','/api/v1/auth/resend-confirmation':'resend-confirmation','/api/v1/auth/request-recovery':'request-recovery','/api/v1/auth/reset-password':'reset-password'} as Record<string,CredentialPurpose>)[path];
      if(path==='/api/v1/auth/encryption-key'||purpose) {
        if(!credentials) throw new ApiError(503,'SERVICE_UNAVAILABLE');
        throttle(req.socket.remoteAddress ?? 'unknown');
        if(path.endsWith('/encryption-key')) {
          if(method!=='GET') throw new ApiError(405,'METHOD_NOT_ALLOWED');
          return json(res,200,await credentials.issue());
        }
        if(method!=='POST') throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(!purpose) throw new ApiError(404,'NOT_FOUND');
        const recovery=purpose==='request-recovery'||purpose==='reset-password';
        if(recovery ? config?.recoveryEnabled!==true : purpose!=='sign-in'&&!config?.registrationEnabled) throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const b=await credentials.decrypt(await body(req),purpose);
        if(purpose==='request-recovery') return json(res,202,await gateway.requestRecovery(b.email));
        if(purpose==='reset-password') return json(res,200,await gateway.resetPassword(b.email,b.code!,b.password!));
        if(purpose==='register') return json(res,202,await gateway.register(b.email,b.password!));
        if(purpose==='verify-email') return json(res,200,await gateway.verifyEmail(b.email,b.code!));
        if(purpose==='resend-confirmation') return json(res,202,await gateway.resendConfirmation(b.email));
        return json(res,200,await gateway.signIn(b.email,b.password!,req.headers['x-talaworks-session-renewal']==='1'));
      }
      // External identity reauthentication is not yet implemented.
      if(path==='/api/v1/auth/identities/disconnect') throw new ApiError(503,'SERVICE_UNAVAILABLE');
      if(path==='/api/v1/pricing/annual'&&method==='GET')return json(res,200,await gateway.publicRpc('tw_c2_annual_prices',{}));
      const token=bearer(req);
      const admitted=storageAdmission?.(req,token);
      const verifyActor=async()=>{
        const current=await gateway.verifiedTransferActor(token);
        if(admitted&&(current.principalId!==admitted.principalId||current.sessionId!==admitted.sessionId))throw new ApiError(403,'ACCESS_DENIED');
        return current;
      };
      if(path==='/api/v1/private-owner-files'){
        if(!config?.ownerFiles)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='POST')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(req.url!==path||!origin||origin!==config?.allowedOrigin||
           req.headers['x-talaworks-contract']!=='2026-11-30.v1')throw new ApiError(400,'INVALID_REQUEST');
        const actor=await verifyActor();
        throttle('owner-files:'+actor.principalId);
        return await config.ownerFiles(req,res);
      }
      // The candidate bridge must prove actor continuity before application
      // parsing or caller RPCs; machine operations reverify the same binding.
      if(config?.dashboardReadsEnabled===true && (path==='/api/v1/action-center'||path==='/api/v1/group-dashboard')) {
        if(!dataEnabled || config.dataProcessingEnabled!==true) throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='POST') throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(req.url!==path || !origin || origin!==config.allowedOrigin ||
           req.headers['x-talaworks-contract']!=='2026-11-30.v1') throw new ApiError(400,'INVALID_REQUEST');
        // Verify the live native identity before dispatch on write-enabled hosts.
        const writes=config.dashboardWritesEnabled===true;
        const verifiedPrincipal=(admitted || writes)
          ? (await verifyActor()).principalId : (await gateway.verify(token))?.id;
        if(!verifiedPrincipal)throw new ApiError(401,'SIGN_IN_REQUIRED');
        throttle('dashboard:'+verifiedPrincipal);
        const input=await body(req);
        if((input.action==='queue'||(writes&&input.action==='assign')) && input.expectedActor!==verifiedPrincipal)throw new ApiError(403,'ACCESS_DENIED');
        return json(res,200,await dashboardCommand(path,input,gateway,token,writes,config.mailDeliveryConfigured===true));
      }
      if(admitted)await verifyActor();else await gateway.verify(token);
      if(path==='/api/v1/auth/sign-out' && method==='POST') {
        await gateway.signOut(token);return json(res,200,{status:'signed_out'});
      }
      if(path==='/api/v1/auth/session' && method==='GET') return json(res,200,await gateway.rpc('tw_c2_session',token));
      if(path==='/api/v1/capabilities' && method==='GET') {
        return json(res,200,{contractVersion:'2026-11-30.v1',capabilities:{acceptedInvitationFlow:config?.organizationRoutesReviewed!==false,organizationProfileEditing:false,organizationOwnershipTransfer:false,organizationMultiGroupAssignment:false,groupInvitationAcceptance:false,groupDirectory:config?.groupDirectoryEnabled===true,groupIntakeSettings:config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true,dataIntake:config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true&&config?.dataIntakeEnabled===true,dataProcessing:config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true&&config?.dataIntakeEnabled===true&&config?.dataProcessingEnabled===true,...(receiptLookupEnabled?{receiptLookup:true}:{}),...(repeatStatusEnabled?{repeatStatus:true}:{}),...(applicantPagesEnabled?{applicantPages:true}:{}),...(receivedPagesEnabled?{receivedPages:true}:{}),attachmentPlanning:config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true&&config?.dataIntakeEnabled===true&&config?.dataProcessingEnabled===true&&config?.attachmentPlanningEnabled===true,attachmentDownload:Boolean(attachmentService?.download&&config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true&&config?.dataIntakeEnabled===true&&config?.dataProcessingEnabled===true&&config?.attachmentPlanningEnabled===true),fileLifecycle:Boolean(attachmentService?.fileLifecycle&&config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true&&config?.dataIntakeEnabled===true&&config?.dataProcessingEnabled===true&&config?.attachmentPlanningEnabled===true),attachmentPages:attachmentPagesEnabled(),draftAttachmentPages:draftAttachmentPagesEnabled(),approvalOutputManagement:outputManagementEnabled(),approvalRulePublication:approvalRulesEnabled(),staffOutputPages:staffOutputPagesEnabled(),staffOutputTransfers:staffOutputTransfersEnabled(),attachmentMultipart:attachmentMultipartEnabled(),staffOutputMultipart:staffOutputMultipartEnabled(),approvalOutputDownloads:outputDownloadsEnabled(),releasedOutputPages:outputPagesEnabled(),attachmentTransfer:Boolean(attachmentService&&config?.groupDirectoryEnabled===true&&config?.groupIntakeSettingsEnabled===true&&config?.dataIntakeEnabled===true&&config?.dataProcessingEnabled===true&&config?.attachmentPlanningEnabled===true)}});
      }
      const fileControl=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory\/([^/]+)\/file-intake-control$/);
      const fileIntake=path.match(/^\/api\/v1\/file-intake\/([^/]+)\/([^/]+)\/(form|drafts)$/);
      const fileCommand=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/file-commands$/);
      if(fileControl||fileIntake||fileCommand){
        if(!dataEnabled||config?.dataProcessingEnabled!==true||config?.attachmentPlanningEnabled!==true||!attachmentService?.fileLifecycle)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const verify=verifyActor;
        if(fileControl){
          const scope={orgId:id(fileControl[1]),groupId:id(fileControl[2])};
          if(method==='GET')return json(res,200,await attachmentService.fileLifecycle(verify,{kind:'control',...scope}));
          if(method==='POST'){
            const b=await body(req);
            if(Object.keys(b).sort().join(',')!=='confirm,expectedRevision'||b.confirm!==true||typeof b.expectedRevision!=='number'||!Number.isInteger(b.expectedRevision)||b.expectedRevision<1||b.expectedRevision>=2147483647)throw new ApiError(400,'INVALID_REQUEST');
            return json(res,200,await attachmentService.fileLifecycle(verify,{kind:'open',...scope,revision:b.expectedRevision}));
          }
        }
        if(fileIntake){
          const scope={orgId:id(fileIntake[1]),groupId:id(fileIntake[2])};
          if(fileIntake[3]==='form'&&method==='GET')return json(res,200,await attachmentService.fileLifecycle(verify,{kind:'form',...scope}));
          if(fileIntake[3]==='drafts'&&method==='POST'){
            const b=dataIntakeInput('create',await body(req));
            return json(res,201,await attachmentService.fileLifecycle(verify,{kind:'create',...scope,version:b.p_version!,key:b.p_key!}));
          }
        }
        if(fileCommand&&method==='POST'){
          const b=dataIntakeInput('command',await body(req));
          if(b.p_command!=='save'&&b.p_command!=='submit')throw new ApiError(400,'INVALID_REQUEST');
          return json(res,200,await attachmentService.fileLifecycle(verify,{kind:'command',submissionId:id(fileCommand[1]),revision:b.p_revision!,command:b.p_command,values:b.p_values??null}));
        }
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const multipart=multipartRoute(path);
      if(multipart){
        // Close rejected requests with an unread body rather than reusing that connection.
        try{
        if(!multipartHandler||!(multipart.draftId===null?attachmentMultipartEnabled():staffOutputMultipartEnabled()))throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='POST')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(parsed.search)throw new ApiError(400,'INVALID_REQUEST');
        throttle('multipart:'+req.socket.remoteAddress);
        return json(res,200,await multipartHandler(req,res,multipart,verifyActor));
        }catch(e){if(!req.complete&&!res.headersSent)res.setHeader('connection','close');throw e;}
      }
      const staffTransfer=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/output-drafts\/([^/]+)\/output-reservations(?:\/([^/]+)\/transfer)?$/);
      if(staffTransfer){
        if(!staffOutputTransfersEnabled()||!attachmentService?.reserveOutput||!attachmentService.transferOutput)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='POST')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if([...parsed.searchParams.keys()].length)throw new ApiError(400,'INVALID_REQUEST');
        const submission=id(staffTransfer[1]),draft=id(staffTransfer[2]),verify=verifyActor;
        throttle('attachment:'+req.socket.remoteAddress);
        if(staffTransfer[3]){
          const reservation=id(staffTransfer[3]),headers=transferHeaders(req);
          const raw=await attachmentService.transferOutput(verify,submission,draft,reservation,req,res);
          try{return json(res,200,parseOutputReceipt(raw,submission,draft,headers.revision,headers.length));}catch{throw new ApiError(503,'SERVICE_UNAVAILABLE');}
        }
        const input=reserveInput(await body(req));
        const raw=await attachmentService.reserveOutput(verify,submission,draft,input);
        try{return json(res,201,parseOutputReservation(raw,submission,draft,input));}catch{throw new ApiError(503,'SERVICE_UNAVAILABLE');}
      }
      const staffOutput=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/(staff-output-pages|staff-output-commands)$/);
      if(staffOutput){
        if(!staffOutputPagesEnabled()||!attachmentService?.staffOutputPage||!attachmentService.staffOutputCommand)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const verify=verifyActor;
        throttle('approval-output:'+req.socket.remoteAddress);
        if(staffOutput[2]==='staff-output-pages'&&method==='GET'){
          const input=staffPageRequest(staffOutput[1],parsed.searchParams);
          return json(res,200,staffPageProjection(await attachmentService.staffOutputPage(verify,input),input));
        }
        if(staffOutput[2]==='staff-output-commands'&&method==='POST'){
          if([...parsed.searchParams.keys()].length)throw new ApiError(400,'INVALID_REQUEST');
          const submission=id(staffOutput[1]),input=staffCommandInput(await body(req));
          return json(res,200,staffCommandReceipt(await attachmentService.staffOutputCommand(verify,submission,input.caseRevision,input.command),submission,input));
        }
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const acknowledgment=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/output-acknowledgment$/);
      if(acknowledgment){
        if(!outputPagesEnabled()&&!outputDownloadsEnabled())throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='POST')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(parsed.search)throw new ApiError(400,'INVALID_REQUEST');
        throttle('approval-output:'+req.socket.remoteAddress);
        return json(res,200,await gateway.rpc('tw_d2_acknowledge_output',token,{p_id:id(acknowledgment[1]),...acknowledgmentInput(await body(req))}));
      }
      const outputPage=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/approval-output-pages$/);
      if(outputPage){
        if(!outputPagesEnabled()||!attachmentService?.outputPage)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='GET')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        const input=attachmentPageRequest(outputPage[1],parsed.searchParams);
        throttle('approval-output:'+req.socket.remoteAddress);
        const raw=await attachmentService.outputPage(verifyActor,input.submissionId,input.after,input.limit);
        try{return json(res,200,parseReleasedOutputPage(raw,input));}catch{throw new ApiError(503,'SERVICE_UNAVAILABLE');}
      }
      const outputRoute=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/(approval-outputs|output-management)(?:\/([^/]+)\/download)?$/);
      if(outputRoute){
        if(!attachmentService||!(outputRoute[2]==='approval-outputs'?(outputDownloadsEnabled()||!!outputRoute[3]&&outputPagesEnabled()):outputManagementEnabled()))throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const submission=id(outputRoute[1]),verify=verifyActor;
        throttle('approval-output:'+req.socket.remoteAddress);
        if(outputRoute[2]==='approval-outputs'){
          if(!attachmentService.outputDownload||!outputRoute[3]&&!attachmentService.outputList)throw new ApiError(503,'SERVICE_UNAVAILABLE');
          if(method!=='GET')throw new ApiError(405,'METHOD_NOT_ALLOWED');
          if(outputRoute[3])return await attachmentService.outputDownload(verify,submission,id(outputRoute[3]),res);
          return json(res,200,await attachmentService.outputList!(verify,submission));
        }
        if(outputRoute[3])throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(!attachmentService.outputManagement)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method==='GET')return json(res,200,await attachmentService.outputManagement(verify,submission));
        if(method==='POST'){
          const b=await body(req);
          let command;try{command=parseOutputCommand(b);}catch{throw new ApiError(400,'INVALID_REQUEST');}
          return json(res,200,await attachmentService.outputManagement(verify,submission,command));
        }
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const draftPage=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/draft-attachment-pages$/);
      if(draftPage){
        if(!draftAttachmentPagesEnabled())throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='GET')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        const input=draftPageRequest(draftPage[1],parsed.searchParams);
        throttle('attachment-read:'+req.socket.remoteAddress);
        const raw=await gateway.rpc('tw_d2_my_attachment_page',token,{p_submission:input.submissionId,p_revision:input.revision,p_after:input.after,p_limit:input.limit});
        return json(res,200,draftPageProjection(raw,input));
      }
      const attachmentPage=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/submitted-attachment-pages$/);
      if(attachmentPage){
        if(!attachmentPagesEnabled())throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='GET')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        const input=attachmentPageRequest(attachmentPage[1],parsed.searchParams);
        throttle('attachment-read:'+req.socket.remoteAddress);
        const raw=await gateway.rpc('tw_d2_submitted_attachment_page',token,{p_submission:input.submissionId,p_after:input.after,p_limit:input.limit});
        return json(res,200,attachmentPageProjection(raw,input));
      }
      const downloads=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/submitted-attachments(?:\/([^/]+)\/download)?$/);
      if(downloads){
        if(!dataEnabled||config?.dataProcessingEnabled!==true||config?.attachmentPlanningEnabled!==true||!attachmentService?.download)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='GET')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        const submission=id(downloads[1]);
        if(!downloads[2])return json(res,200,await gateway.rpc('tw_d2_submitted_attachments',token,{p_submission:submission}));
        throttle('attachment-read:'+req.socket.remoteAddress);
        return await attachmentService.download(verifyActor,submission,id(downloads[2]),res);
      }
      const removal=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/attachment-reservations\/([^/]+)\/remove$/);
      if(removal){
        if(!dataEnabled||config?.dataProcessingEnabled!==true||config?.attachmentPlanningEnabled!==true||!attachmentService)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='POST')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        const b=await body(req);
        if(Object.keys(b).sort().join(',')!=='confirm,expectedRevision'||b.confirm!==true||typeof b.expectedRevision!=='number'||!Number.isInteger(b.expectedRevision)||b.expectedRevision<1||b.expectedRevision>=2147483647)throw new ApiError(400,'INVALID_REQUEST');
        return json(res,200,await gateway.rpc('tw_d2_request_attachment_removal',token,{p_submission:id(removal[1]),p_res:id(removal[2]),p_revision:b.expectedRevision,p_confirm:true}));
      }
      const fileRoute=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/(attachments|attachment-reservations)(?:\/([^/]+)\/transfer)?$/);
      if(fileRoute){
        if(!dataEnabled||config?.dataProcessingEnabled!==true||config?.attachmentPlanningEnabled!==true||!attachmentService)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const submission=id(fileRoute[1]),verify=verifyActor;
        if(fileRoute[2]==='attachments'&&!fileRoute[3]&&method==='GET')return json(res,200,await gateway.rpc('tw_d2_my_attachment_status',token,{p_submission:submission}));
        if(fileRoute[2]==='attachment-reservations'&&method==='POST'){
          if(!attachmentService.fileLifecycle)throw new ApiError(503,'SERVICE_UNAVAILABLE');
          throttle('attachment:'+req.socket.remoteAddress);
          if(fileRoute[3])return json(res,200,await attachmentService.transfer(verify,submission,id(fileRoute[3]),req,res));
          return json(res,201,await attachmentService.reserve(verify,submission,reserveInput(await body(req))));
        }
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const attachmentPublication=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory\/([^/]+)\/publish-attachment-rules$/);
      if(attachmentPublication){
        if(!dataEnabled||config?.dataProcessingEnabled!==true||config?.attachmentPlanningEnabled!==true)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method==='POST')return json(res,200,await gateway.rpc('tw_d2_publish_attachment_rules',token,{p_org:id(attachmentPublication[1]),p_group:id(attachmentPublication[2]),...attachmentPublicationInput(await body(req))}));
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const attachmentPlan=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory\/([^/]+)\/attachment-plan$/);
      if(attachmentPlan){
        if(!dataEnabled||config?.dataProcessingEnabled!==true||config?.attachmentPlanningEnabled!==true)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const scope={p_org:id(attachmentPlan[1]),p_group:id(attachmentPlan[2])};
        if(method==='GET')return json(res,200,await gateway.rpc('tw_d2_attachment_plan',token,scope));
        if(method==='POST')return json(res,200,await gateway.rpc('tw_d2_save_attachment_plan',token,{...scope,...attachmentPlanInput(await body(req))}));
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const control=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory\/([^/]+)\/intake-control$/);
      const lookup=path.match(/^\/api\/v1\/(?:organizations\/([^/]+)\/)?data-receipt-lookup$/);
      if(lookup){
        if(!receiptLookupEnabled||(lookup[1]&&config?.dataProcessingEnabled!==true))throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='POST')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(req.url!==path)throw new ApiError(400,'INVALID_REQUEST');
        const input=await body(req);
        if(Object.keys(input).join(',')!=='receiptId')throw new ApiError(400,'INVALID_REQUEST');
        const scope={p_receipt:id(input.receiptId),p_org:lookup[1]?id(lookup[1]):null};
        return json(res,200,await gateway.rpc('tw_d1_receipt_lookup',token,scope));
      }
      const applicantPage=path.match(/^\/api\/v1\/data-submission-pages(?:\/([^/]+))?$/);
      const activity=path.match(/^\/api\/v1\/data-intake\/([^/]+)\/([^/]+)\/(my-activity|my-repeat-status)$/);
      if(applicantPage||activity){
        if(!applicantPagesEnabled)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='GET')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(req.url!==path)throw new ApiError(400,'INVALID_REQUEST');
        if(activity){
          const repeat=activity[3]==='my-repeat-status';
          if(repeat&&!repeatStatusEnabled)throw new ApiError(503,'SERVICE_UNAVAILABLE');
          const scope={p_org:id(activity[1]),p_group:id(activity[2])};
          return json(res,200,await gateway.rpc(repeat?'tw_d1_my_repeat_status':'tw_d1_my_activity',token,scope));
        }
        return json(res,200,await gateway.rpc('tw_d1_my_page',token,{p_after:applicantPage?.[1]?id(applicantPage[1]):null}));
      }
      const includeClosure=config?.receivedClosureEnabled===true&&req.headers.accept===closureProfile;
      const receivedPage=path.match(/^\/api\/v1\/organizations\/([^/]+)\/data-received-pages(?:\/([^/]+))?$/);
      if(receivedPage){
        if(!receivedPagesEnabled)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(method!=='GET')throw new ApiError(405,'METHOD_NOT_ALLOWED');
        if(parsed.search)throw new ApiError(400,'INVALID_REQUEST');
        const scope={p_org:id(receivedPage[1]),p_after:receivedPage[2]?id(receivedPage[2]):null};
        if(includeClosure)return json(res,200,await gateway.rpc('tw_d2_received_closure',token,{...scope,p_paged:true}));
        return json(res,200,await gateway.rpc('tw_d1_received_page',token,scope));
      }
      const received=path.match(/^\/api\/v1\/organizations\/([^/]+)\/data-received(?:\/([^/]+)\/([^/]+)(?:\/(commands))?)?$/);
      const myHistory=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/history$/);
      if(control||received||myHistory){
        if(!dataEnabled||config?.dataProcessingEnabled!==true)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(control){
          const scope={p_org:id(control[1]),p_group:id(control[2])};
          if(method==='GET')return json(res,200,await gateway.rpc('tw_d1_intake_control',token,scope));
          if(method==='POST')return json(res,200,await gateway.rpc('tw_d1_set_intake',token,{...scope,...dataProcessingInput('control',await body(req))}));
        }
        if(received){
          const org={p_org:id(received[1])};
          if(!received[2]&&method==='GET'){
            if(includeClosure)return json(res,200,await gateway.rpc('tw_d2_received_closure',token,{...org,p_after:null,p_paged:false}));
            return json(res,200,await gateway.rpc('tw_d1_received',token,org));
          }
          if(received[2]){
            const scope={...org,p_group:id(received[2]),p_id:id(received[3])};
            if(!received[4]&&method==='GET')return json(res,200,await gateway.rpc('tw_d1_staff_detail',token,scope));
            if(received[4]&&method==='POST')return json(res,200,await gateway.rpc('tw_d1_staff_command',token,{...scope,...dataProcessingInput('staff',await body(req))}));
          }
        }
        if(myHistory&&method==='GET')return json(res,200,await gateway.rpc('tw_d1_my_history',token,{p_id:id(myHistory[1])}));
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const approvalRules=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory\/([^/]+)\/approval-rules$/);
      if(approvalRules){
        if(!approvalRulesEnabled())throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(parsed.search)throw new ApiError(400,'INVALID_REQUEST');
        const scope={p_org:id(approvalRules[1]),p_group:id(approvalRules[2])};
        if(method==='GET')return json(res,200,await gateway.rpc('tw_d2_approval_rules',token,scope));
        if(method==='POST')return json(res,200,await gateway.rpc('tw_d2_publish_approval_rules',token,{...scope,...approvalPublicationInput(await body(req))}));
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const publish=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory\/([^/]+)\/publish-rules$/);
      const dataGroup=path.match(/^\/api\/v1\/data-intake\/([^/]+)\/([^/]+)\/(form|drafts)$/);
      const mine=path.match(/^\/api\/v1\/data-submissions(?:\/([^/]+)(?:\/(commands))?)?$/);
      if(publish||dataGroup||mine){
        if(!dataEnabled)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        if(publish&&method==='POST'){
          const scope={p_org:id(publish[1]),p_group:id(publish[2])};
          const input=dataIntakeInput('publish',await body(req));
          // Older clients cannot explicitly review the loss of a document policy.
          if(config?.approvalRulePublicationEnabled===true){
            const current=await gateway.rpc('tw_d2_approval_rules',token,scope) as {revision?:number;approval?:{policy?:string}}|null;
            if(current?.revision!==input.p_revision||current?.approval?.policy!=='status_only')throw new ApiError(409,'CONFLICT_REFRESH_AND_RETRY');
          }
          return json(res,200,await gateway.rpc('tw_d1_publish_rules',token,{...scope,...input}));
        }
        if(dataGroup){
          const scope={p_org:id(dataGroup[1]),p_group:id(dataGroup[2])};
          if(dataGroup[3]==='form'&&method==='GET')return json(res,200,await gateway.rpc('tw_d1_data_form',token,scope));
          if(dataGroup[3]==='drafts'&&method==='POST')return json(res,201,await gateway.rpc('tw_d1_create_draft',token,{...scope,...dataIntakeInput('create',await body(req))}));
        }
        if(mine){
          if(!mine[1]&&method==='GET')return json(res,200,await gateway.rpc('tw_d1_my_list',token));
          if(mine[1]&&!mine[2]&&method==='GET')return json(res,200,await gateway.rpc('tw_d1_my_submission',token,{p_id:id(mine[1])}));
          if(mine[1]&&mine[2]&&method==='POST')return json(res,200,await gateway.rpc('tw_d1_draft_command',token,{p_id:id(mine[1]),...dataIntakeInput('command',await body(req))}));
        }
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const intakeSettings=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory\/([^/]+)\/intake-settings$/);
      if(intakeSettings){
        if(config?.groupDirectoryEnabled!==true||config?.groupIntakeSettingsEnabled!==true)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const scope={p_org:id(intakeSettings[1]),p_group:id(intakeSettings[2])};
        if(method==='GET')return json(res,200,await gateway.rpc('tw_c3_group_intake_detail',token,scope));
        if(method==='POST')return json(res,200,await gateway.rpc('tw_c3_group_intake_command',token,{...scope,...intakeInput(await body(req))}));
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      const directory=path.match(/^\/api\/v1\/organizations\/([^/]+)\/group-directory(?:\/([^/]+)(?:\/(commands))?)?$/);
      if(directory){
        if(config?.groupDirectoryEnabled!==true)throw new ApiError(503,'SERVICE_UNAVAILABLE');
        const oid=id(directory[1]);
        if(!directory[2]&&method==='GET')return json(res,200,await gateway.rpc('tw_c3_group_directory_list',token,{p_org:oid}));
        if(!directory[2]&&method==='POST')return json(res,201,await gateway.rpc('tw_c3_group_directory_create',token,{p_org:oid,...groupDirectoryInput('create',await body(req))}));
        if(directory[2]){
          const gid=id(directory[2]);
          if(!directory[3]&&method==='GET')return json(res,200,await gateway.rpc('tw_c3_group_directory_detail',token,{p_org:oid,p_group:gid}));
          if(directory[3]&&method==='POST')return json(res,200,await gateway.rpc('tw_c3_group_directory_command',token,{p_org:oid,p_group:gid,...groupDirectoryInput('command',await body(req))}));
        }
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      if(path==='/api/v1/organizations') {
        if(method==='GET') return json(res,200,await gateway.rpc('tw_c2_orgs',token));
        if(method==='POST') {
          const b=await body(req);
          if(Object.keys(b).join(',')!=='name')throw new ApiError(400,'INVALID_REQUEST');
          return json(res,201,await gateway.rpc('tw_c2_create_org',token,{p_name:str(b.name,120)}));
        }
        throw new ApiError(405,'METHOD_NOT_ALLOWED');
      }
      if(path==='/api/v1/invitations' && method==='GET') return json(res,200,await gateway.rpc('tw_c2_invites',token));
      const accept=path.match(/^\/api\/v1\/invitations\/([^/]+)\/accept$/);
      if(accept && method==='POST') {
        if(Object.keys(await body(req)).length!==0)throw new ApiError(400,'INVALID_REQUEST');
        return json(res,200,await gateway.rpc('tw_c2_accept_invite',token,{p_invite:id(accept[1])}));
      }
      const org=path.match(/^\/api\/v1\/organizations\/([^/]+)(?:\/(invitations|members|seat-priority|annual-review|annual-payment|annual-checkout)(?:\/([^/]+))?)?$/);
      if(org) {
        const oid=id(org[1]);
        if(!org[2] && method==='GET') return json(res,200,projectOrganizationDetail(await gateway.rpc('tw_c2_org_detail',token,{p_org:oid}),oid));
        if(org[2]==='annual-payment' && !org[3] && method==='GET'){
          const status=await gateway.rpc('tw_c2_annual_payment_status',token,{p_org:oid});
          if(annualBilling)return json(res,200,{...status,checkoutAvailable:!status.paymentReview});
          // Preserve the legacy read contract on deployments without payment authority.
          const {checkoutAvailable:ignored,...readOnly}=status;
          return json(res,200,readOnly);
        }
        if(org[2]==='annual-checkout'&&!org[3]&&method==='POST'){
          if(!annualBilling)throw new ApiError(503,'SERVICE_UNAVAILABLE');
          if(parsed.search||!origin||origin!==config?.allowedOrigin||req.headers['x-talaworks-contract']!=='2026-11-30.v1')
            throw new ApiError(400,'INVALID_REQUEST');
          const input=await body(req);
          const controller=new AbortController();
          res.once('close',()=>controller.abort());
          const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(45000)]);
          return json(res,200,await annualBilling(gateway,token,oid,input,signal));
        }
        if(org[2]==='annual-review' && !org[3] && (method==='GET'||method==='POST')) {
          const data=method==='POST'?await body(req):null;
          if(method==='POST'&&(!data||Object.keys(data).sort().join(',')!=='additionalDatabaseGb,managedStorageTb,revision,staffSeats,version'||
             ![data.revision,data.version,data.staffSeats,data.additionalDatabaseGb,data.managedStorageTb].every(x=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=0)||
             Number(data.version)>2147483647||Number(data.revision)>2147483645||Number(data.staffSeats)>999999999||Number(data.additionalDatabaseGb)>100000||Number(data.managedStorageTb)>1000))
            throw new ApiError(400,'INVALID_REQUEST');
          return json(res,200,await gateway.rpc('tw_c2_php_review',token,{
            p_org:oid,p_version:data?.version??null,p_revision:data?.revision??null,p_staff:data?.staffSeats??null,
            p_db:data?.additionalDatabaseGb??null,p_tb:data?.managedStorageTb??null
          }));
        }
        if(org[2]==='seat-priority' && !org[3] && method==='POST') {
          const data=await body(req);
          if(!data||Object.keys(data).sort().join(',')!=='priority,revision'||
             typeof data.revision!=='number'||!Number.isSafeInteger(data.revision)||data.revision<0||data.revision>=2147483647||
             !Array.isArray(data.priority)||data.priority.length>500||data.priority.some(x=>typeof x!=='string')||
             new Set(data.priority).size!==data.priority.length)throw new ApiError(400,'INVALID_REQUEST');
          return json(res,200,await gateway.rpc('tw_c2_seat_priority',token,{
            p_org:oid,p_revision:data.revision,p_priority:data.priority.map(x=>id(x))
          }));
        }
        if(org[2]==='invitations' && !org[3] && method==='POST') {
          const b=await body(req);
          if(Object.keys(b).some(k=>!['email','createGroups'].includes(k)) || (b.createGroups!==undefined && typeof b.createGroups!=='boolean')) throw new ApiError(400,'INVALID_REQUEST');
          return json(res,201,await gateway.rpc('tw_c2_invite',token,{p_org:oid,p_email:str(b.email,254),p_create:b.createGroups===true}));
        }
        if(org[2]==='members' && org[3] && method==='POST'){
          const note=revocationNote(await body(req));
          return json(res,200,await gateway.rpc('tw_c2_revoke_member',token,{p_org:oid,p_target:id(org[3]),p_note:note}));
        }
        if(org[2]==='members' && org[3] && method==='DELETE') return json(res,200,await gateway.rpc('tw_c2_revoke_member',token,{p_org:oid,p_target:id(org[3])}));
      }
      // Old narrow owner-only endpoints are not compatible with the expanded frontend.
      // Never route them through the old candidate or manufacture full DTOs.
      throw new ApiError(503,'SERVICE_UNAVAILABLE');
    }catch(error){
      if(res.headersSent||res.destroyed)return;
      if(multipartRequest&&(!req.complete||req.headers['transfer-encoding']!==undefined||req.headers['content-length']!==undefined&&req.headers['content-length']!=='0'))res.setHeader('connection','close');
      const e=error instanceof ApiError?error:new ApiError(500,'REQUEST_FAILED');
      return json(res,e.status,{error:e.code});
    }
  });
  // Node otherwise emits 100 Continue before the request listener, bypassing
  // multipart header admission. Preserve existing behavior for other routes.
  function expectation(req:IncomingMessage,res:ServerResponse,known:boolean){
    let multipart=false;
    try{multipart=multipartRoute(new URL(req.url??'/','http://localhost').pathname)!==null;}catch{
      res.setHeader('connection','close');return json(res,400,{error:'INVALID_REQUEST'});
    }
    if(multipart||!known){
      res.setHeader('connection','close');
      return json(res,multipart?400:417,{error:'INVALID_REQUEST'});
    }
    res.writeContinue();server.emit('request',req,res);
  }
  server.on('checkContinue',(req,res)=>expectation(req,res,true));
  server.on('checkExpectation',(req,res)=>expectation(req,res,false));
  return server;
}
