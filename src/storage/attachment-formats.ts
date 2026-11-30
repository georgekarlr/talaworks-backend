export const ATTACHMENT_MIMES=['application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain'] as const;
export type AttachmentMime=typeof ATTACHMENT_MIMES[number];
export function isAttachmentMime(value:unknown):value is AttachmentMime{
 return typeof value==='string'&&(ATTACHMENT_MIMES as readonly string[]).includes(value);
}
export function isOfficeMime(mime:AttachmentMime){
 return mime.startsWith('application/vnd.openxmlformats-officedocument.');
}
