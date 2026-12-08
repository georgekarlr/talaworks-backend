// Linux CI only: sample descendant workerd processes, not isolate memory.
// Never print process arguments, environment, credentials or arbitrary paths.
import {readFileSync,readdirSync} from 'node:fs';
function read(path){try{return readFileSync(path,'utf8');}catch{return '';}}
function children(pid){
 const ids=new Set();
 try{for(const tid of readdirSync('/proc/'+pid+'/task')){
  for(const id of read('/proc/'+pid+'/task/'+tid+'/children').trim().split(/\s+/))if(/^\d+$/.test(id))ids.add(id);
 }}catch{}
 return ids;
}
function snapshot(){
 const seen=new Set(),queue=[String(process.pid)],rows=new Map();
 while(queue.length&&seen.size<64){
  const pid=queue.shift();if(seen.has(pid))continue;seen.add(pid);
  for(const id of children(pid))queue.push(id);
  if(pid===String(process.pid)||read('/proc/'+pid+'/comm').trim()!=='workerd')continue;
  const status=read('/proc/'+pid+'/status'),stat=read('/proc/'+pid+'/stat');
  const rss=Number(status.match(/^VmRSS:\s+(\d+) kB$/m)?.[1]);
  const fields=stat.slice(stat.lastIndexOf(')')+2).split(' ');
  const ticks=Number(fields[11])+Number(fields[12]);
  if(Number.isSafeInteger(rss)&&Number.isSafeInteger(ticks))rows.set(pid,{rss,ticks});
 }
 return rows;
}
export function startWorkerdSample(){
 const baseline=snapshot();let peak=0,samples=0,maxProcesses=0;const final=new Map();
 function sample(){
  const rows=snapshot();if(!rows.size)return;
  samples++;maxProcesses=Math.max(maxProcesses,rows.size);
  peak=Math.max(peak,[...rows.values()].reduce((s,r)=>s+r.rss,0));
  for(const [pid,row] of rows)final.set(pid,row);
 }
 sample();const timer=setInterval(sample,20);timer.unref();
 return ()=>{
  clearInterval(timer);sample();
  if(!samples||!baseline.size||[...final.keys()].some(pid=>!baseline.has(pid))){
   console.log('WORKERD PROCESS SAMPLE: unavailable or process set changed; no isolate measurement inferred');return;
  }
  const baselineRss=[...baseline.values()].reduce((s,r)=>s+r.rss,0);
  const ticks=[...final.entries()].reduce((s,[pid,r])=>s+Math.max(0,r.ticks-baseline.get(pid).ticks),0);
  console.log('WORKERD PROCESS SAMPLE: '+JSON.stringify({scope:'descendant process RSS, not isolate heap',intervalMs:20,samples,maxProcesses,baselineRssKiB:baselineRss,sampledPeakRssKiB:peak,cpuTickDelta:ticks}));
 };
}
