// Offline only. The input and output never require provider keys.
import {planCentralManagedGroups,planManagedGroups} from '../src/storage/managed-group-plan.ts';
try{
 const args=process.argv.slice(2);
 const central=args[0]==='--central';
 if(args.length!==(central?1:2)||process.stdin.isTTY)throw Error();
 const chunks:Buffer[]=[];
 let size=0;
 for await(const chunk of process.stdin){
  size+=chunk.length;
  if(size>16777216)throw Error();
  chunks.push(chunk);
 }
 const input:unknown=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(Buffer.concat(chunks)));
 const plan=central?planCentralManagedGroups(input):planManagedGroups(args[0],args[1],input);
 process.stdout.write(JSON.stringify(plan,null,2)+'\n');
}catch{
 process.stderr.write('MANAGED_GROUP_PLAN_DENIED\n');
 process.exitCode=1;
}
