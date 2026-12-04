import {runRestrictedTlsProbe} from '../src/ops/restricted-tls-probe.ts';
// Only run on the authorized deployment host with separately provisioned credentials.
const result=await runRestrictedTlsProbe(process.argv.slice(2),process.env);
(result.exitCode===0?process.stdout:process.stderr).write(result.message+'\n');
process.exitCode=result.exitCode;
