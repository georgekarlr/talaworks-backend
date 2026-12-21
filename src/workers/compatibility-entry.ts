// Inactive profile. No checkout command, webhook receiver or payment reader.
import {env} from 'cloudflare:workers';
import {createCompatibilityWorker} from './compatibility-runtime.ts';

const {worker,compatibilityBaseDispatch}=createCompatibilityWorker(env);
export {compatibilityBaseDispatch};
export default worker;
