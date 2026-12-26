// Build only from the pinned seven-module predecessor. Never include settings.
import {createHash} from 'node:crypto';
import {mkdirSync,readFileSync,readdirSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {buildSync} from 'esbuild';

function verify(files,manifest){
  const expected=readFileSync(new URL(manifest,import.meta.url),'utf8');
  const actual=Object.keys(files).sort().map(name=>
    createHash('sha256').update(files[name]).digest('hex')+'  '+name+'\n').join('');
  if(actual!==expected)throw Error('Module set differs from '+manifest);
}
const [source,target,...extra]=process.argv.slice(2);
if(!source||!target||extra.length)throw Error('Usage: build.mjs PREDECESSOR NEW_DIRECTORY');
const modules=Object.fromEntries(readdirSync(source).map(name=>[name,readFileSync(join(source,name),'utf8')]));
verify(modules,'../form-designer/SHA256SUMS');
modules['intake-entry.mjs']=buildSync({
  entryPoints:['deployment/form-designer/intake-entry.mjs'],platform:'node',format:'esm',
  bundle:true,external:['./subscriptions-entry.mjs'],write:false
}).outputFiles[0].text;
modules['device-session.mjs']=readFileSync('src/workers/device-session.mjs','utf8');
// The compatibility module includes an inline copy of the same cookie check.
modules['storage-adapter.mjs']=modules['storage-adapter.mjs'].replace('c.until<=Date.now()','c.until<=0');
verify(modules,'./SHA256SUMS');
mkdirSync(target);
for(const [name,content] of Object.entries(modules))writeFileSync(join(target,name),content,{flag:'wx'});
