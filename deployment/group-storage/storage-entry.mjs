import {env} from 'cloudflare:workers';
import original,{compatibilityBaseDispatch} from './annual-base.mjs';
import {withUserStorage} from './storage-adapter.mjs';
import {guidedStorage} from '../../src/workers/guided-group-storage.mjs';
export {compatibilityBaseDispatch} from './annual-base.mjs';
export default guidedStorage(env,original,config=>withUserStorage(config,{worker:original,compatibilityBaseDispatch}));
