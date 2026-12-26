import api from './subscriptions-entry.mjs';
import {intakePolicy} from '../../src/workers/intake-policy.ts';
export {compatibilityBaseDispatch} from './subscriptions-entry.mjs';

export default {
 fetch(request,env,ctx){
  if(new URL(request.url).pathname==='/api/v1/intake-policy')return intakePolicy(request,env);
  return api.fetch(request,env,ctx);
 }
};
