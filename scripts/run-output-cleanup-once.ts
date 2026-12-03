import {runOutputCleanupOnce} from '../src/storage/byos-cleanup-worker.ts';
// Explicit single reservation only; no scanning, automatic retries or scheduling.
try{
 if(process.argv.length!==4)throw Error();
 const mode=process.argv[2];
 if(mode!=='byos'&&mode!=='talaworks_managed')throw Error();
 await runOutputCleanupOnce(process.env,process.argv[3],mode);
 process.stdout.write('Output cleanup capacity release confirmed.\n');
}catch{
 process.stderr.write('Output cleanup outcome unconfirmed; inspect server status before retrying.\n');
 process.exitCode=1;
}
