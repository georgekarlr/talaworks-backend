// CI-only harness, never packaged or deployed. All bindings are synthetic.
import {createHostedAttachmentMachineClient,type HostedMachineConfig} from '../../src/storage/hosted-machine-token-provider.ts';
export default {
 async fetch(_request:Request,env:Record<string,unknown>){
  const response=(ready:boolean)=>Response.json({ready},{headers:{'cache-control':'no-store'}});
  try{
   const config=JSON.parse(String(env.MACHINE_FIXTURE_CONFIG)) as HostedMachineConfig;
   const client=createHostedAttachmentMachineClient(config);
   // Cross-purpose calls must fail before token issuance.
   let denied=false;
   try{
    if(config.purpose==='transfer')await client.cleanup('applicantTarget',{});
    else await client.transfer('reserve',{});
   }catch{denied=true;}
   if(!denied)return response(false);
   // Parallel calls share a token only within this invocation. RPCs still
   // verify independently. Repeated dispatch creates a completely new scope.
   const result=await Promise.all([client.probe(),client.probe()]);
   return response(result.every(Boolean));
  }catch{return response(false);}
 }
};
