import {createBridgeHost,type BridgeOptions} from './host.ts';
import {bridgeFailure} from './api.ts';

// Connections and native authorization belong to one fetch invocation.
// The binding factory owns the two pools and must close them on partial setup failure.
export function bridgeWorker<Env>(connect:(env:Env,request:Request)=>Promise<{
  options:BridgeOptions;close:()=>Promise<void>
}>){
  return {
    async fetch(request:Request,env:Env){
      try{
        const {options,close}=await connect(env,request);
        try{return await createBridgeHost(options)(request);}
        finally{await close();}
      }catch(error){return bridgeFailure(error);}
    }
  };
}
