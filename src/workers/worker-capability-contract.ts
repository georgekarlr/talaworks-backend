// Shared exact API-only capability contract. Storage flags must remain false
// in the compatibility application, independent of any staged env flags.
export const WORKER_CONTRACT_VERSION='2026-11-30.v1';
const baseKeys=['acceptedInvitationFlow','organizationProfileEditing','organizationOwnershipTransfer','organizationMultiGroupAssignment','groupInvitationAcceptance','groupDirectory','groupIntakeSettings','dataIntake','dataProcessing','attachmentPlanning'] as const;
const storageKeys=['attachmentDownload','fileLifecycle','attachmentPages','draftAttachmentPages','approvalOutputManagement','staffOutputPages','staffOutputTransfers','attachmentMultipart','staffOutputMultipart','approvalOutputDownloads','releasedOutputPages','attachmentTransfer'] as const;
const allKeys=[...baseKeys,...storageKeys].sort().join(',');
function record(x:unknown):x is Record<string,unknown>{return !!x&&typeof x==='object'&&!Array.isArray(x);}
export function assertStorageFreeCapabilities(raw:unknown){
 if(!record(raw)||Object.keys(raw).sort().join(',')!=='capabilities,contractVersion'||raw.contractVersion!==WORKER_CONTRACT_VERSION||
 !record(raw.capabilities)||Object.keys(raw.capabilities).sort().join(',')!==allKeys||Object.values(raw.capabilities).some(v=>typeof v!=='boolean')||
 storageKeys.some(k=>(raw.capabilities as Record<string,unknown>)[k]!==false))throw Error('CAPABILITY_CONTRACT_UNAVAILABLE');
 return Object.freeze({...raw.capabilities}) as Readonly<Record<typeof baseKeys[number]|typeof storageKeys[number],boolean>>;
}
