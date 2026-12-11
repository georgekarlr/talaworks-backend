// Operator-only offline input/output. No provider or database access.
import {readFileSync} from 'node:fs';
import {createCanonicalDestinationProvisioningPlan} from '../src/storage/canonical-destination-provisioning.ts';
try{
 const input=readFileSync(0);
 if(input.byteLength>65536)throw Error();
 const plan=createCanonicalDestinationProvisioningPlan(JSON.parse(input.toString('utf8')));
 process.stdout.write(JSON.stringify(plan,null,2)+'\n');
}catch{
 process.stderr.write('CANONICAL_DESTINATION_PROVISIONING_DENIED\n');
 process.exitCode=1;
}
