// Inactive source-review inventory, NOT a provider allowlist or admission grant.
// Never use these results to forward HTTP, mint a permit or attest quiescence.
export const WRITER_ADAPTER_OPERATIONS=Object.freeze([
 'b2_authorize_account','b2_get_upload_url','b2_get_upload_part_url',
 'b2_upload_file','b2_start_large_file','b2_upload_part','b2_finish_large_file',
 'b2_cancel_large_file','b2_delete_file_version','b2_list_buckets',
 'b2_download_file_by_id','b2_list_file_versions','b2_list_unfinished_large_files',
 'b2_list_parts','b2_get_file_info'
] as const);
type Operation=typeof WRITER_ADAPTER_OPERATIONS[number];
type Role='transfer'|'multipart-transfer'|'inspection'|'cleanup'|'multipart-cleanup';
type Surface='d2-applicant'|'d2-output'|'d3-workflow'|'maintenance'|'d3-inspection'|'d3-cleanup'|'diagnostic';
type WriterClass='upload-token'|'single-upload'|'multipart-start'|'multipart-part'|'multipart-finish'|'multipart-cancel'|'delete-version';
type Scope='credential-namespace'|'multipart-session'|'physical-object'|'read-only-review';
const common=['b2_authorize_account','b2_list_buckets'] as const;
const listing=['b2_list_file_versions','b2_list_unfinished_large_files'] as const;
const multipartRead=['b2_list_parts','b2_get_file_info'] as const;
const read='b2_download_file_by_id';
const roleOperations:Readonly<Record<Role,readonly Operation[]>>=Object.freeze({
 transfer:Object.freeze([...common,read,'b2_get_upload_url','b2_upload_file'] as const),
 'multipart-transfer':Object.freeze([...common,read,...listing,...multipartRead,'b2_start_large_file','b2_get_upload_part_url','b2_upload_part','b2_finish_large_file'] as const),
 inspection:Object.freeze([...common,read,...listing,...multipartRead] as const),
 cleanup:Object.freeze([...common,...listing,'b2_delete_file_version'] as const),
 'multipart-cleanup':Object.freeze([...common,...listing,'b2_list_parts','b2_cancel_large_file','b2_delete_file_version'] as const)
});
const surfaceRoles:Readonly<Record<Surface,readonly Role[]>>=Object.freeze({
 'd2-applicant':['transfer','multipart-transfer'], 'd2-output':['transfer','multipart-transfer'],
 'd3-workflow':['transfer','multipart-transfer'], maintenance:['cleanup','multipart-cleanup'],
 'd3-inspection':['inspection'], 'd3-cleanup':['cleanup','multipart-cleanup'],
 diagnostic:['transfer','multipart-transfer','cleanup','multipart-cleanup']
});
const writerClasses:Readonly<Partial<Record<Operation,WriterClass>>>=Object.freeze({
 b2_get_upload_url:'upload-token',b2_get_upload_part_url:'upload-token',b2_upload_file:'single-upload',
 b2_start_large_file:'multipart-start',b2_upload_part:'multipart-part',b2_finish_large_file:'multipart-finish',
 b2_cancel_large_file:'multipart-cancel',b2_delete_file_version:'delete-version'
});
// These are minimum review obligations, never authorization. Account tokens
// can reach multiple objects; a separate namespace credential journal is
// required even for startup probes or failed/ambiguous authorization calls.
export function describeWriterAdapterReview(surface:unknown,role:unknown,operation:unknown){
 if(typeof surface!=='string'||!Object.hasOwn(surfaceRoles,surface)||typeof role!=='string'||!Object.hasOwn(roleOperations,role)||
 typeof operation!=='string'||!WRITER_ADAPTER_OPERATIONS.includes(operation as Operation))return undefined;
 const s=surface as Surface,r=role as Role,o=operation as Operation;
 if(!surfaceRoles[s].includes(r)||!roleOperations[r].includes(o))return undefined;
 if(s==='diagnostic'&&o!=='b2_authorize_account'&&o!=='b2_list_buckets')return undefined;
 // D3 exact cleanup is not another ordinary writer permit. The existing
 // approved generation/cancel target and spend must be reviewed separately.
 if(s==='d3-cleanup'&&r==='multipart-cleanup'&&(o==='b2_delete_file_version'||o==='b2_list_parts'))return undefined;
 const writerClass=writerClasses[o]??null;
 const scope:Scope=o==='b2_authorize_account'||o==='b2_get_upload_url'?'credential-namespace':
 o==='b2_get_upload_part_url'||o==='b2_upload_part'||o==='b2_finish_large_file'||o==='b2_cancel_large_file'?'multipart-session':
 writerClass?'physical-object':'read-only-review';
 const requirement=o==='b2_authorize_account'?'credential-issuance-review':
 writerClass==='upload-token'?'token-issuance-review':writerClass&&s==='d3-cleanup'?'exact-cleanup-spend-review':
 writerClass?'writer-dispatch-review':'read-review';
 return Object.freeze({surface:s,credentialRole:r,operation:o,scope,writerClass,requirement,execution:'disabled' as const});
}
