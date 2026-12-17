// Offline only. The input and output never require provider keys.
import {readFileSync} from 'node:fs';
import {planManagedGroups} from '../src/storage/managed-group-plan.ts';
try{
 const input=readFileSync(0);
 if(input.length>16777216||process.argv.length!==4)throw Error();
 const plan=planManagedGroups(process.argv[2],process.argv[3],JSON.parse(input.toString('utf8')));
 process.stdout.write(JSON.stringify(plan,null,2)+'\n');
}catch{
 process.stderr.write('MANAGED_GROUP_PLAN_DENIED\n');
 process.exitCode=1;
}
