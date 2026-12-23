// Shared exact capability envelope. This module is not a serving entrypoint.
export const WORKER_CONTRACT_VERSION='2026-11-30.v1';
const baseKeys=['acceptedInvitationFlow','organizationProfileEditing','organizationOwnershipTransfer','organizationMultiGroupAssignment','groupInvitationAcceptance','groupDirectory','groupIntakeSettings','dataIntake','dataProcessing','attachmentPlanning'] as const;
export const STORAGE_CAPABILITY_KEYS=Object.freeze(['attachmentDownload','fileLifecycle','attachmentPages','draftAttachmentPages','approvalOutputManagement','staffOutputPages','staffOutputTransfers','attachmentMultipart','staffOutputMultipart','approvalOutputDownloads','releasedOutputPages','attachmentTransfer'] as const);
type CapabilityKey=typeof baseKeys[number]|typeof STORAGE_CAPABILITY_KEYS[number];
const legacyKeys=[...baseKeys,...STORAGE_CAPABILITY_KEYS].sort().join(',');
const currentKeys=[...baseKeys,...STORAGE_CAPABILITY_KEYS,'approvalRulePublication'].sort().join(',');
const record=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
const fail=():never=>{throw Error('CAPABILITY_CONTRACT_UNAVAILABLE');};
function parse(raw:unknown){
 if(!record(raw)||Object.keys(raw).sort().join(',')!=='capabilities,contractVersion'||raw.contractVersion!==WORKER_CONTRACT_VERSION||
  !record(raw.capabilities)||Object.values(raw.capabilities).some(v=>typeof v!=='boolean'))return fail();
 // Applicant pages require intake. Staff pages additionally require processing.
 const flags=raw.capabilities;
 const intake=flags.dataIntake===true&&flags.groupDirectory===true&&flags.groupIntakeSettings===true;
 if('receiptLookup' in flags && (flags.receiptLookup!==true||!intake))return fail();
 if('applicantPages' in flags && (flags.applicantPages!==true||!intake))return fail();
 if('receivedPages' in flags && (flags.receivedPages!==true||!intake||flags.dataProcessing!==true))return fail();
 if('repeatStatus' in flags && (flags.repeatStatus!==true||flags.applicantPages!==true||flags.dataProcessing!==true))return fail();
 const keys=Object.keys(flags).filter(k=>k!=='receiptLookup'&&k!=='receivedPages'&&k!=='applicantPages'&&k!=='repeatStatus').sort().join(',');
 if(keys!==legacyKeys&&(keys!==currentKeys||raw.capabilities.approvalRulePublication!==false))return fail();
 return {...raw.capabilities} as Record<CapabilityKey,boolean>&Partial<Record<'receiptLookup'|'applicantPages'|'receivedPages'|'repeatStatus',true>>;
}
export function assertStorageFreeCapabilities(raw:unknown){
 const flags=parse(raw);
 if(STORAGE_CAPABILITY_KEYS.some(k=>flags[k]!==false))return fail();
 return Object.freeze(flags);
}
// Use for compatibility source composition only: an implemented adapter
// does not establish availability. No billing or future identity flags.
export function projectInactiveStorageCapabilities(raw:unknown){
 const flags=parse(raw);
 for(const k of STORAGE_CAPABILITY_KEYS)flags[k]=false;
 return Object.freeze({contractVersion:WORKER_CONTRACT_VERSION,capabilities:Object.freeze(flags)});
}
