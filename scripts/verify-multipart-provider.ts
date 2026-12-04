import {runMultipartProviderProbe} from '../src/ops/multipart-provider-probe.ts';
const result=await runMultipartProviderProbe(process.argv.slice(2),process.env);
(result.exitCode===0?process.stdout:process.stderr).write(result.message+'\n');
process.exitCode=result.exitCode;
