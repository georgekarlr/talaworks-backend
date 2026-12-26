// Reuse only the exact seven-module predecessor. The standalone helper has
// no imports. Inline the same implementation used by the typed serving code.
import {readFileSync,writeFileSync,mkdirSync,readdirSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {transformSync} from 'esbuild';
import {join} from 'node:path';
const [source,target]=process.argv.slice(2);
const files=Object.fromEntries(readdirSync(source).map(n=>[n,readFileSync(join(source,n),'utf8')]));
function verify(manifest){
 const actual=Object.keys(files).sort().map(k=>createHash('sha256').update(files[k]).digest('hex')+'  '+k+'\n').join('');
 if(actual!==readFileSync(new URL(manifest,import.meta.url),'utf8'))throw Error('Unexpected module set');
}
verify('../interactive-runtime/SHA256SUMS');
const name='storage-adapter.mjs';
const helper=transformSync(readFileSync('src/workers/storage-scope-status.ts','utf8'),{loader:'ts',minify:false}).code.trim().replace(/^export /,'');
const before='T=await s(b,R,x,C.signal);';
const after='T=await ('+helper+')(x,C.signal,transport=>s(b,R,transport,C.signal));if(T===null)return Response.json({error:"ACCESS_DENIED"},{status:403,headers:{"cache-control":"no-store"}});';
if(files[name].split(before).length!==2)throw Error('Unexpected scope call');
files[name]=files[name].replace(before,after);
verify('./SHA256SUMS');
mkdirSync(target);
for(const [key,code] of Object.entries(files))writeFileSync(join(target,key),code,{flag:'wx'});
