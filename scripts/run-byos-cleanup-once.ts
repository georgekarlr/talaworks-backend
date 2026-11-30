import {runByosCleanupOnce} from '../src/storage/byos-cleanup-worker.ts';
// Operator-only explicit invocation. No daemon, automatic discovery or retry.
// Do not print target IDs, credentials, paths, provider diagnostics or file data.
try{
 if(process.argv.length!==3)throw Error();
 await runByosCleanupOnce(process.env,process.argv[2]);
 process.stdout.write('Cleanup capacity release confirmed.\n');
}catch{
 process.stderr.write('Cleanup outcome unconfirmed; inspect server status before retrying.\n');
 process.exitCode=1;
}
