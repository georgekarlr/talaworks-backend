import type {TransferClaim,AttachmentReceipt} from './attachment-transfer.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {isAttachmentMime} from './attachment-formats.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const id=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const fail=():never=>{throw new Error('ATTACHMENT_REPOSITORY_UNAVAILABLE');};
function obj(x:unknown):Record<string,unknown>{if(!x||typeof x!=='object'||Array.isArray(x))return fail();return x as Record<string,unknown>;}
export function claimProjection(x:unknown,reservationId:string,revision:number):TransferClaim{
 const p=obj(x);
 if(p.reservationId!==reservationId||p.draftRevision!==revision||!id(p.destinationId)||!id(p.objectId)||!id(p.attemptId)||!integer(p.expectedBytes,1,MAX_STAGED_BYTES)||typeof p.expectedSha256!=='string'||!/^[0-9a-f]{64}$/.test(p.expectedSha256)||!isAttachmentMime(p.expectedMime)||!Array.isArray(p.allowedMimeTypes)||p.allowedMimeTypes.length!==1||p.allowedMimeTypes[0]!==p.expectedMime||!integer(p.expiresAt,1,Number.MAX_SAFE_INTEGER))return fail();
 return {reservationId,draftRevision:revision,destinationId:p.destinationId,objectId:p.objectId,attemptId:p.attemptId,expectedBytes:p.expectedBytes,expectedSha256:p.expectedSha256,expectedMime:p.expectedMime,allowedMimeTypes:[p.expectedMime],expiresAt:p.expiresAt};
}
export function receipt(x:unknown,submissionId:string,revision:number):AttachmentReceipt{
 const p=obj(x);
 if(p.submissionId!==submissionId||p.revision!==revision+1||!id(p.attachmentId)||!id(p.slotId)||!integer(p.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(p.mime))return fail();
 return {attachmentId:p.attachmentId,submissionId,slotId:p.slotId,revision:revision+1,bytes:p.bytes,mime:p.mime};
}
