import {ApiError} from './gateway.ts';

// The legacy DELETE remains strictly bodyless. POST must explicitly identify
// and confirm the operation so an omitted note never silently revokes access.
export function revocationNote(input: Record<string,unknown>): string {
  if (Object.keys(input).sort().join(',') !== 'action,confirm,note' ||
      input.action !== 'revoke' || input.confirm !== true ||
      typeof input.note !== 'string' || !input.note.trim() || input.note.length > 500 ||
      input.note.includes('\0')) throw new ApiError(400,'INVALID_REQUEST');
  return input.note.trim();
}
