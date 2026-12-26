import api from './storage-entry.mjs';
import {subscriptionHandler} from './subscription-handler.mjs';
export {compatibilityBaseDispatch} from './storage-entry.mjs';
export default {fetch:subscriptionHandler(api)};
