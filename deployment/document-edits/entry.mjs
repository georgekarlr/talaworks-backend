import api from './intake-core.mjs';
import {documentEdits} from '../../src/workers/document-edits.ts';
export {compatibilityBaseDispatch} from './intake-core.mjs';
export default {
 fetch(request,env,ctx){
  if(new URL(request.url).pathname==='/api/v1/document-edit')return documentEdits(request,env);
  return api.fetch(request,env,ctx);
 }
};
export {managedKey,matchesManagedBucket} from '../../src/storage/managed-application-key.ts';
export {documentRemovalStore} from '../../src/storage/b2-private-store.ts';
