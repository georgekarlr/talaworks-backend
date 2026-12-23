import {runManagedBucketProbe} from '../src/ops/managed-bucket-probe.ts';

const result=await runManagedBucketProbe(process.argv.slice(2),process.env);
(result.exitCode===0?process.stdout:process.stderr).write(result.message+'\n');
process.exitCode=result.exitCode;
