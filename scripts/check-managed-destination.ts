// Read one scoped B2 configuration from a secret pipe. Never take key material
// on the command line, forward it to psql, or print provider responses.
import {spawnSync} from 'node:child_process';
import {checkManagedDestination} from '../src/storage/managed-preflight.ts';

async function run(){
 const [orgId,groupId,destinationId,mode]=process.argv.slice(2);
 if(process.argv.length!==6||!['--check','--record','--activate'].includes(mode)||!process.env.PGSERVICE||process.stdin.isTTY)throw Error();
 const chunks:Buffer[]=[];
 let size=0;
 for await(const chunk of process.stdin){
  size+=chunk.length;if(size>16384)throw Error();
  chunks.push(chunk);
 }
 const config:unknown=JSON.parse(Buffer.concat(chunks).toString('utf8'));
 const env:NodeJS.ProcessEnv={};
 for(const k of ['PATH','HOME','PGSERVICE','PGSERVICEFILE','PGPASSFILE','PGSYSCONFDIR','SYSTEMROOT']){
  if(process.env[k])env[k]=process.env[k];
 }
 // A blocking psql call can delay delivery of the abort event.
 const deadline=performance.now()+60000;
 const signal=AbortSignal.timeout(60000);
 return checkManagedDestination({orgId,groupId,destinationId},config,mode==='--activate'?'activate':mode==='--record',async(target,before,record,activation)=>{
  const query=activation
   ? "SELECT tw_identity.activate_managed_group_v1(:'org'::uuid,:'grp'::uuid,:'dest'::uuid,NULLIF(:'before'::jsonb,'null'::jsonb));"
   : "SELECT tw_identity.managed_preflight_v1(:'org'::uuid,:'grp'::uuid,:'dest'::uuid,NULLIF(:'before'::jsonb,'null'::jsonb),:'record'::boolean);";
  const remaining=Math.floor(deadline-performance.now());
  if(remaining<=0)throw Error();
  const response=spawnSync('psql',['-X','-qAt','-w','-v','ON_ERROR_STOP=1',
   '-v','org='+target.orgId,'-v','grp='+target.groupId,'-v','dest='+target.destinationId,
   '-v','before='+JSON.stringify(before),'-v','record='+String(record)],{
    encoding:'utf8',env,timeout:Math.min(12000,remaining),maxBuffer:16384,killSignal:'SIGKILL',
    input:`BEGIN;
SET LOCAL lock_timeout='4s';
SET LOCAL statement_timeout='8s';
${query}
COMMIT;
`});
  if(performance.now()>=deadline||response.status!==0||response.error)throw Error();
  return JSON.parse(response.stdout);
 },signal);
}
run().then(result=>process.stdout.write(JSON.stringify(result)+'\n')).catch(()=>{
 process.stderr.write('MANAGED_DESTINATION_NOT_CONFIRMED\n');
 process.exitCode=1;
});
