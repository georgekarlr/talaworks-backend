import {env} from "cloudflare:workers";
import original, {compatibilityBaseDispatch} from "./worker.mjs";
import {withUserStorage} from "./storage-adapter.mjs";
export {AnnualCheckoutReader,compatibilityBaseDispatch} from "./worker.mjs";
export default withUserStorage(env,{worker:original,compatibilityBaseDispatch});
