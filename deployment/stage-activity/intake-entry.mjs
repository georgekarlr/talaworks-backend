import api from './subscriptions-entry.mjs';
import {intakePolicy} from '../../src/workers/intake-policy.ts';
export {compatibilityBaseDispatch} from './subscriptions-entry.mjs';

export default {
 fetch(request,env,ctx){
  if(['/api/v1/group-dashboard','/api/v1/intake-policy','/api/v1/form-design','/api/v1/form-runtime','/api/v1/connected-outcomes','/api/v1/case-activity','/api/v1/action-center'].includes(new URL(request.url).pathname))return intakePolicy(request,env);
  return api.fetch(request,env,ctx);
 }
};
