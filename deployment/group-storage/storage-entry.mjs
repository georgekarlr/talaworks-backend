import {env} from 'cloudflare:workers';
import original,{compatibilityBaseDispatch} from './worker.mjs';
import {withUserStorage} from './storage-adapter.mjs';
import {guidedStorage} from '../../src/workers/guided-group-storage.mjs';
export {AnnualCheckoutReader,compatibilityBaseDispatch} from './worker.mjs';
export default guidedStorage(env,original,config=>withUserStorage(config,{worker:original,compatibilityBaseDispatch}));
