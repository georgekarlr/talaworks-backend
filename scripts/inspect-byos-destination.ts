import {protectedFile} from '../src/storage/attachment-runtime-config.ts';
import {inspectByosConnection} from '../src/storage/byos-private-store.ts';
// Explicit operator invocation. No object writes, database connection or runtime enablement.
// Never pass key material in command-line arguments or print the connection object.
try{
 const path=process.env.TALAWORKS_BYOS_CONNECTION_FILE;
 if(!path)throw Error();
 const input:unknown=JSON.parse(protectedFile(path,16384));
 const result=await inspectByosConnection(input,AbortSignal.timeout(45000));
 process.stdout.write(JSON.stringify(result)+'\n');
}catch{
 process.stderr.write('BYOS scope inspection failed; no readiness or binding was recorded.\n');
 process.exitCode=1;
}
