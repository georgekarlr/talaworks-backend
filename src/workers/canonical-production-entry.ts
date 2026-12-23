// Billing-free review profile with independently gated user-session storage.
import {env} from 'cloudflare:workers';
import {createCompatibilityWorker} from './compatibility-runtime.ts';
import {withUserStorage} from './user-storage-worker.ts';

export {USER_STORAGE_RELEASE} from './user-storage-worker.ts';
export default withUserStorage(env,createCompatibilityWorker(env));
