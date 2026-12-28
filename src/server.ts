import {prepareOwnerFiles} from './http/owner-runtime.ts';
import { createApp } from './http/app.ts';
import {prepareAttachmentRuntime} from './storage/attachment-runtime.ts';

const host = process.env.HOST ?? '127.0.0.1';
const port = Number(process.env.PORT ?? 8080);
if (!Number.isInteger(port) || port < 1 || port > 65535) {
  throw new Error('PORT must be an integer between 1 and 65535');
}
const url = process.env.SUPABASE_URL;
const publishableKey = process.env.SUPABASE_PUBLISHABLE_KEY;
const privateKeyPem=process.env.TALAWORKS_AUTH_PRIVATE_KEY_PEM;
const keyId=process.env.TALAWORKS_AUTH_KEY_ID;
const challengeSecret=process.env.TALAWORKS_AUTH_CHALLENGE_SECRET;
const credentialConfig=privateKeyPem && keyId && challengeSecret ? {privateKeyPem,keyId,challengeSecret} : undefined;
const ownerFiles=await prepareOwnerFiles(process.env);
const attachmentRuntime=await prepareAttachmentRuntime(process.env);
const dashboardReadsEnabled=process.env.TALAWORKS_DASHBOARD_READS_ENABLED==='true';
const server = createApp(url && publishableKey ? {url,publishableKey,dashboardReadsEnabled,ownerFiles,
  mailDeliveryConfigured:process.env.TALAWORKS_MAIL_DELIVERY_CONFIGURED==='true',
  dashboardWritesEnabled:dashboardReadsEnabled && process.env.TALAWORKS_DASHBOARD_WRITES_ENABLED==='true',
  allowedOrigin:process.env.FRONTEND_ORIGIN,credentialConfig,registrationEnabled:process.env.TALAWORKS_REGISTRATION_ENABLED==='true',renewalEnabled:process.env.TALAWORKS_SESSION_RENEWAL_ENABLED==='true',recoveryEnabled:process.env.TALAWORKS_PASSWORD_RECOVERY_ENABLED==='true',groupDirectoryEnabled:process.env.TALAWORKS_GROUP_DIRECTORY_ENABLED==='true',groupIntakeSettingsEnabled:process.env.TALAWORKS_GROUP_INTAKE_SETTINGS_ENABLED==='true',dataIntakeEnabled:process.env.TALAWORKS_DATA_INTAKE_ENABLED==='true',dataProcessingEnabled:process.env.TALAWORKS_DATA_PROCESSING_ENABLED==='true',receiptLookupEnabled:process.env.TALAWORKS_RECEIPT_LOOKUP_ENABLED==='true',repeatStatusEnabled:process.env.TALAWORKS_REPEAT_STATUS_ENABLED==='true',applicantPagesEnabled:process.env.TALAWORKS_APPLICANT_PAGES_ENABLED==='true',receivedClosureEnabled:process.env.TALAWORKS_RECEIVED_CLOSURE_ENABLED==='true',receivedPagesEnabled:process.env.TALAWORKS_RECEIVED_PAGES_ENABLED==='true',attachmentPlanningEnabled:process.env.TALAWORKS_ATTACHMENT_PLANNING_ENABLED==='true',attachmentPagesEnabled:process.env.TALAWORKS_ATTACHMENT_PAGES_ENABLED==='true',draftAttachmentPagesEnabled:process.env.TALAWORKS_DRAFT_ATTACHMENT_PAGES_ENABLED==='true',multipartHttpEnabled:process.env.TALAWORKS_MULTIPART_HTTP_ENABLED==='true'&&process.env.TALAWORKS_MULTIPART_HTTP_REVIEWED==='true'} : undefined,fetch,attachmentRuntime?.service,attachmentRuntime?.multipart);
server.requestTimeout = 15_000;
server.headersTimeout = 10_000;
server.listen(port, host, () => {
  console.log('TalaWorks API listening on ' + host + ':' + port);
});
for (const signal of ['SIGINT', 'SIGTERM'] as const) {
  process.once(signal, () => {
    server.close(()=>{void (attachmentRuntime?.close()??Promise.resolve()).then(()=>process.exit(0),()=>process.exit(1));});
    setTimeout(() => process.exit(1), 10_000).unref();
  });
}
