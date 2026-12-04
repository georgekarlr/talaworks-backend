import {createHealthOnlyServer} from '../src/ops/health-only.ts';
const server=createHealthOnlyServer();
server.on('error',()=>{process.stderr.write('Health-only backend unavailable.\n');process.exitCode=1;});
server.listen(8080,'127.0.0.1',()=>process.stdout.write('Health-only backend listening locally; application unavailable.\n'));
for(const signal of ['SIGINT','SIGTERM'] as const)process.once(signal,()=>{
 server.close(()=>{process.exitCode=0;});
 setTimeout(()=>{server.closeAllConnections();process.exitCode=1;},5000).unref();
});
