// Internal B2 multipart contract. Not an enabled upload route.
// Provider limits: https://www.backblaze.com/docs/cloud-storage-large-files
// https://www.backblaze.com/docs/cloud-storage-create-large-files-with-the-native-api
export const B2_MULTIPART_MIN_PART_BYTES=5_000_000;
export const B2_MULTIPART_MAX_PART_BYTES=5_000_000_000;
export const B2_MULTIPART_MAX_PARTS=10_000;
export const B2_MULTIPART_MAX_BYTES=10_000_000_000_000;
export const PREFERRED_PART_BYTES=8*1024*1024;
const fail=():never=>{throw Error('MULTIPART_CONTRACT_INVALID');};
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const sha1=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{40}$/.test(x);
const sha256=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
export type MultipartGeometry={bytes:number;partBytes:number;partCount:number};
export type PartGeometry={partNumber:number;offset:number;bytes:number};
// Preferred size is a planning preference, not an attachment policy maximum.
// The current binary adapter must NOT allocate these potentially large parts.
export function planMultipart(bytes:number,preferred=PREFERRED_PART_BYTES):MultipartGeometry{
 if(!integer(bytes,B2_MULTIPART_MIN_PART_BYTES+1,B2_MULTIPART_MAX_BYTES)||!integer(preferred,B2_MULTIPART_MIN_PART_BYTES,B2_MULTIPART_MAX_PART_BYTES))return fail();
 const partBytes=Math.min(bytes-1,Math.max(preferred,Math.ceil(bytes/B2_MULTIPART_MAX_PARTS)));
 const partCount=Math.ceil(bytes/partBytes);
 if(partCount<2||partCount>B2_MULTIPART_MAX_PARTS)return fail();
 return {bytes,partBytes,partCount};
}
export function validateMultipartGeometry(g:MultipartGeometry){
 if(!integer(g.bytes,B2_MULTIPART_MIN_PART_BYTES+1,B2_MULTIPART_MAX_BYTES)||!integer(g.partBytes,B2_MULTIPART_MIN_PART_BYTES,B2_MULTIPART_MAX_PART_BYTES)||!integer(g.partCount,2,B2_MULTIPART_MAX_PARTS)||Math.ceil(g.bytes/g.partBytes)!==g.partCount)return fail();
 return g;
}
export function partGeometry(g:MultipartGeometry,partNumber:number):PartGeometry{
 validateMultipartGeometry(g);
 if(!integer(partNumber,1,g.partCount))return fail();
 const offset=(partNumber-1)*g.partBytes;
 return {partNumber,offset,bytes:Math.min(g.partBytes,g.bytes-offset)};
}
export type PartIntent=PartGeometry&{sha1:string;sha256:string};
export function parsePartIntent(raw:unknown,g:MultipartGeometry):PartIntent{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='bytes,offset,partNumber,sha1,sha256')return fail();
 const p=raw as Record<string,unknown>;
 if(!integer(p.partNumber,1,g.partCount)||!sha1(p.sha1)||!sha256(p.sha256))return fail();
 const expected=partGeometry(g,p.partNumber);
 if(p.offset!==expected.offset||p.bytes!==expected.bytes)return fail();
 return {...expected,sha1:p.sha1,sha256:p.sha256};
}
export type MultipartProgress=MultipartGeometry&{sessionId:string;state:'start_pending'|'uploading'|'finalize_pending';confirmedParts:number;confirmedBytes:number;pendingPart:number|null};
export function parseMultipartProgress(raw:unknown):MultipartProgress{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='bytes,confirmedBytes,confirmedParts,partBytes,partCount,pendingPart,sessionId,state')return fail();
 const p=raw as MultipartProgress;
 const g=validateMultipartGeometry({bytes:p.bytes,partBytes:p.partBytes,partCount:p.partCount});
 if(!id(p.sessionId)||!['start_pending','uploading','finalize_pending'].includes(p.state)||!integer(p.confirmedParts,0,g.partCount)||p.confirmedBytes!==Math.min(g.bytes,p.confirmedParts*g.partBytes)||!(p.pendingPart===null||p.pendingPart===p.confirmedParts+1&&p.pendingPart<=g.partCount))return fail();
 if(p.state==='start_pending'&&(p.confirmedParts!==0||p.pendingPart!==null)||p.state==='finalize_pending'&&(p.confirmedParts!==g.partCount||p.pendingPart!==null))return fail();
 return {...g,sessionId:p.sessionId,state:p.state,confirmedParts:p.confirmedParts,confirmedBytes:p.confirmedBytes,pendingPart:p.pendingPart};
}
// Exact provider evidence is checked against the server-computed intent.
// SHA-1 is the provider's transport checksum; full-object SHA-256 is still mandatory.
export function verifyProviderPart(raw:unknown,providerId:string,intent:PartIntent){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const p=raw as Record<string,unknown>;
 if(typeof providerId!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(providerId)||p.fileId!==providerId||p.partNumber!==intent.partNumber||p.contentLength!==intent.bytes||p.contentSha1!==intent.sha1)return fail();
 return {partNumber:intent.partNumber,bytes:intent.bytes,sha1:intent.sha1,sha256:intent.sha256};
}
