import {verifyHealthOnly} from '../src/ops/health-only.ts';
let ok=false;
for(let i=0;i<10&&!ok;i++){
 try{await verifyHealthOnly(8080);ok=true;}catch{if(i<9)await new Promise(resolve=>setTimeout(resolve,250));}
}
(ok?process.stdout:process.stderr).write(ok?'Local backend health verified; application unavailable.\n':'Health-only verification unconfirmed.\n');
process.exitCode=ok?0:1;
