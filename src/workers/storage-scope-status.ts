// Observe only the status of the signed scope resolution call. The existing
// broker owns body limits, cancellation, actor binding and transport errors.
export async function resolveAuthorizedStorage<T>(
  rpc:typeof fetch, signal:AbortSignal, select:(transport:typeof fetch)=>Promise<T>
):Promise<T|null>{
 let denied=false;
 try{
  return await select(async(input,init)=>{
   const response=await rpc(input,init);
   denied=response.status===403;
   return response;
  });
 }catch(error){
  if(denied&&!signal.aborted)return null;
  throw error;
 }
}
