// Shared candidate route and discovery predicates. Composition is not hosted
// readiness. Never use these predicates alone to activate a production route.
import {attachmentPlanningReviewed} from './attachment-planning-routes.ts';
import type {createHttpStorageRuntime} from '../storage/http-storage-runtime.ts';
export type StorageCapabilities=NonNullable<ReturnType<typeof createHttpStorageRuntime>>['capabilities'];
export function workerStorageFeatures(env:Record<string,unknown>,c:StorageCapabilities){
 const limiter=env.TALAWORKS_STORAGE_RATE_LIMITER as {limit?:unknown}|undefined;
 const reviewed=env.TALAWORKS_WORKER_API_REVIEWED==='true'&&env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED==='true'&&env.TALAWORKS_WORKER_STORAGE_ROUTES_REVIEWED==='true'&&env.TALAWORKS_WORKER_ACCEPTANCE_REVIEWED!=='true'&&env.TALAWORKS_WORKER_PROBE_REVIEWED!=='true'&&attachmentPlanningReviewed(env)&&typeof limiter?.limit==='function';
 const base=reviewed&&c.fileLifecycle===true&&c.attachmentTransfer===true&&c.attachmentDownload===true;
 const staffPages=base&&c.staffOutputPages===true;
 const staffTransfers=staffPages&&c.staffOutputTransfers===true;
 const multipart=base&&c.attachmentMultipart===true;
 return {base,staffPages,staffTransfers,multipart,staffMultipart:multipart&&staffTransfers&&c.staffMultipart===true,releasedPages:base&&c.releasedOutputPages===true&&c.approvalOutputDownloads===true};
}
