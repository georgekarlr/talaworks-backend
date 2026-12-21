// Deliberately offline: accepts a non-secret JSON descriptor on stdin and
// writes a plan to stdout. Does not connect to or mutate Cloudflare.
import {readFileSync} from 'node:fs';
import {createCanonicalAdmissionProvisioningPlan} from '../src/workers/canonical-admission-provisioning.ts';
try{
 const input=readFileSync(0);
 if(input.byteLength>8192)throw Error('INVALID_INPUT');
 const plan=createCanonicalAdmissionProvisioningPlan(JSON.parse(input.toString('utf8')));
 process.stdout.write(JSON.stringify(plan,null,2)+'\n');
}catch{
 process.stderr.write('CANONICAL_ADMISSION_PROVISIONING_DENIED\n');
 process.exitCode=1;
}
