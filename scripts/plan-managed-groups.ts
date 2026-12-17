// Offline only. The input and output never require provider keys.
import {readFileSync} from 'node:fs';
import {planManagedGroups} from '../src/storage/managed-group-plan.ts';
try{
 const input=readFileSync(0);
 if(input.length>65536)throw Error();
 const plan=planManagedGroups(JSON.parse(input.toString('utf8')));
 process.stdout.write(JSON.stringify(plan,null,2)+'\n');
}catch{
 process.stderr.write('MANAGED_GROUP_PLAN_DENIED\n');
 process.exitCode=1;
}
