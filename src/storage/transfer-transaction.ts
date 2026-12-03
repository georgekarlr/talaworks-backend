import type {RuntimeDestination} from './destination-manifest.ts';
import type {TransferPool,TransactionConnection,VerifiedActor} from './transfer-repository.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const fail=():never=>{throw new Error('ATTACHMENT_REPOSITORY_UNAVAILABLE');};
export async function transferTransaction<T>(pool:TransferPool,verifyActor:()=>Promise<VerifiedActor>,actorRequired:boolean,work:(c:TransactionConnection)=>Promise<T>,manifest?:readonly RuntimeDestination[]):Promise<T>{
  const actor=actorRequired?await verifyActor():null;
  if(actorRequired&&(!actor||!id(actor.principalId)||!id(actor.sessionId)))return fail();
  const c=await pool.connect();let destroy=false;
  try{
   await c.query('BEGIN');
   await c.query('SET LOCAL ROLE tw_attachment_service');
   await c.query("SET LOCAL statement_timeout = '10s'");
   await c.query("SET LOCAL lock_timeout = '5s'");
   // Verified server binding only. Local transaction settings never persist across pool reuse.
   await c.query("SELECT set_config('request.jwt.claims', $1, true), set_config('request.jwt.claim.sub', $2, true)",[JSON.stringify(actor?{sub:actor.principalId,session_id:actor.sessionId,is_anonymous:false}:{}),actor?.principalId??'']);
   if(actorRequired&&manifest){
    const checked=await c.query('SELECT tw_identity.attachment_bind_runtime($1::jsonb) AS ready',[JSON.stringify(manifest)]);
    if(checked.rows.length!==1||checked.rows[0].ready!==true)return fail();
   }
   const result=await work(c);
   await c.query('COMMIT');return result;
  }catch(e){destroy=true;try{await c.query('ROLLBACK');}catch{}throw e;}
  finally{c.release(destroy);}
 }
