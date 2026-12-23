// Review-only esbuild metafile guard. This does not inspect deployed Workers.
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';

const entrypoints=['src/workers/compatibility-entry.ts','src/workers/canonical-production-entry.ts'];
const inactiveWorkers=/(?:^|\/)src\/workers\/(?:billing-canonical-[^/]+|billing-(?:provider-)?serving|billing-release-policy)\.ts$/;
const annualWorker=/(?:^|\/)src\/workers\/(?:annual-[^/]+|private-annual-[^/]+|paymongo-webhook)\.[cm]?[jt]s$/;
const forbidden=path=>inactiveWorkers.test(path)||annualWorker.test(path)||
 /(?:^|\/)src\/(?:billing\/.+|http\/annual-checkout)\.[cm]?[jt]s$/.test(path);
const record=value=>value!==null&&typeof value==='object'&&!Array.isArray(value);
const normalize=value=>value.replaceAll('\\','/');
const matches=(path,expected)=>normalize(path)===expected||normalize(path).endsWith('/'+expected);
const fail=()=>{throw Error('INACTIVE_BILLING_BUNDLE_REVIEW_FAILED');};

export function assertInactiveBillingBundle(meta,expectedEntry){
 if(!entrypoints.includes(expectedEntry)||!record(meta)||!record(meta.inputs)||!record(meta.outputs))return fail();
 const inputs=Object.keys(meta.inputs),outputs=Object.values(meta.outputs);
 if(inputs.filter(path=>matches(path,expectedEntry)).length!==1||inputs.some(path=>forbidden(normalize(path))))return fail();
 if(outputs.some(output=>!record(output)))return fail();
 const entries=outputs.filter(output=>Object.hasOwn(output,'entryPoint'));
 if(entries.length!==1||typeof entries[0].entryPoint!=='string'||!matches(entries[0].entryPoint,expectedEntry)||!record(entries[0].inputs))return fail();
 const included=Object.keys(entries[0].inputs);
 if(!included.some(path=>matches(path,expectedEntry))||included.some(path=>!Object.hasOwn(meta.inputs,path)||forbidden(normalize(path))))return fail();
 return true;
}

if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 const files=process.argv.slice(2);
 if(files.length!==entrypoints.length)fail();
 for(let i=0;i<files.length;i++)assertInactiveBillingBundle(JSON.parse(readFileSync(files[i],'utf8')),entrypoints[i]);
 console.log('Inactive billing bundle exclusion checks passed for both entrypoints.');
}
