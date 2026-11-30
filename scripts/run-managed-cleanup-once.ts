import {runStorageCleanupOnce} from '../src/storage/byos-cleanup-worker.ts';
try{
 if(process.argv.length!==3)throw Error();
 await runStorageCleanupOnce(process.env,process.argv[2],'talaworks_managed');
 process.stdout.write('Cleanup capacity release confirmed.\n');
}catch{
 process.stderr.write('Cleanup outcome unconfirmed; inspect server status before retrying.\n');
 process.exitCode=1;
}
