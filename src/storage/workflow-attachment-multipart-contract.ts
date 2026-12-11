// Closed D3 geometry within existing 10 MiB staging boundary. No provider
// call, signed operation or route in this contract.
import {planMultipart,parseMultipartProgress,parsePartIntent,partGeometry,type MultipartProgress,type PartIntent} from './multipart-contract.ts';
import {parseWorkflowTransferRequest} from './workflow-attachment-contract.ts';
import {storageId} from './user-storage-repository-scope.ts';
export const WORKFLOW_MULTIPART_MAX=10485760;
const fail=():never=>{throw Error('WORKFLOW_MULTIPART_UNAVAILABLE');};
export function planWorkflowMultipart(bytes:number){
 if(!Number.isSafeInteger(bytes)||bytes<=5000000||bytes>WORKFLOW_MULTIPART_MAX)return fail();
 const g=planMultipart(bytes);
 if(g.partCount!==2||g.partBytes!==Math.min(bytes-1,8388608))return fail();
 return Object.freeze(g);
}
export function parseWorkflowMultipartProgress(raw:unknown,sessionId:string,expectedBytes:number):Readonly<MultipartProgress>{
 const p=parseMultipartProgress(raw),g=planWorkflowMultipart(expectedBytes);
 if(!storageId(sessionId)||p.sessionId!==sessionId||p.bytes!==g.bytes||p.partBytes!==g.partBytes||p.partCount!==g.partCount)return fail();
 return Object.freeze(p);
}
export function parseWorkflowMultipartRequest(raw:unknown){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='request,sessionId')return fail();
 const q=raw as Record<string,unknown>;
 if(!storageId(q.sessionId))return fail();
 return Object.freeze({request:parseWorkflowTransferRequest(q.request),sessionId:q.sessionId});
}
export function parseWorkflowMultipartPart(raw:unknown,progress:MultipartProgress):Readonly<PartIntent>{
 const g=planWorkflowMultipart(progress.bytes),p=parsePartIntent(raw,g);
 if(p.partNumber!==progress.confirmedParts+1||progress.pendingPart!==null||progress.state!=='uploading')return fail();
 return Object.freeze(p);
}
export function workflowMultipartPartGeometry(bytes:number,partNumber:number){
 return Object.freeze(partGeometry(planWorkflowMultipart(bytes),partNumber));
}
