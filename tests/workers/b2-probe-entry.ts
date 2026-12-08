// CI-only entrypoint, never included in the production artifact.
import {probeWorkerB2} from '../../src/workers/b2-provider-probe.ts';
export default {
 async fetch(_request:Request,env:Record<string,unknown>){
  return Response.json(await probeWorkerB2(env),{headers:{'cache-control':'no-store'}});
 }
};
