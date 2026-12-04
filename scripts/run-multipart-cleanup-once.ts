import {runMultipartCleanupCommand} from '../src/ops/multipart-cleanup-command.ts';
import {runMultipartCleanupOnce} from '../src/storage/multipart-cleanup-runtime.ts';
// Operator-only command. Do not use from HTTP, a scheduler or a retry loop.
// Do not print session IDs, credentials, provider coordinates or raw errors.
const controller=new AbortController();
const stop=()=>controller.abort();
process.once('SIGINT',stop);
process.once('SIGTERM',stop);
try{
 const result=await runMultipartCleanupCommand(process.argv.slice(2),process.env,
  (env,id,mode,signal)=>runMultipartCleanupOnce(env,id,mode,undefined,undefined,signal),
  AbortSignal.any([controller.signal,AbortSignal.timeout(60000)]));
 (result.exitCode===0?process.stdout:process.stderr).write(result.message+'\n');
 process.exitCode=result.exitCode;
}finally{
 process.off('SIGINT',stop);
 process.off('SIGTERM',stop);
}
