// Explicit operation-specific bounds. No generic storage limit increase.
export const OWNER_PUBLICATION_BYTES=1048576;
export const OWNER_PUBLICATION_ENVELOPE_BYTES=1052672;
export const OWNER_PUBLICATION_RPC_BYTES=2*OWNER_PUBLICATION_ENVELOPE_BYTES+1024;
export const OWNER_DETAIL_BYTES=1048576;
export const workflowEnvelopeLimit=(operation:string)=>operation==='workflow.ownerPublish'?OWNER_PUBLICATION_ENVELOPE_BYTES:16384;
