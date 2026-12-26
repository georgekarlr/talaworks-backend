import {env} from "cloudflare:workers";
import original, {compatibilityBaseDispatch} from "./annual-base.mjs";
import {withUserStorage} from "./storage-adapter.mjs";
export {compatibilityBaseDispatch} from "./annual-base.mjs";
export default withUserStorage(env,{worker:original,compatibilityBaseDispatch});
