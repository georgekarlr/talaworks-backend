// Offline verification only. Never copies bindings, settings or secret values.
import {createHash} from 'node:crypto';
import {mkdirSync,readFileSync,readdirSync,lstatSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {manualModules} from './modules.mjs';

function manifest(file){
 const lines=readFileSync(new URL(file,import.meta.url),'utf8').trim().split('\n');
 const entries=new Map();
 for(const line of lines){
  const match=/^([a-f0-9]{64})  ([a-z-]+\.mjs)$/.exec(line);
  if(!match||entries.has(match[2]))throw Error('Invalid manifest');
  entries.set(match[2],match[1]);
 }
 return entries;
}
const current=manifest('SHA256SUMS');

function check(name,contents,expected){
 const hash=createHash('sha256').update(contents).digest('hex');
 if(expected.get(name)!==hash)throw Error('Unexpected module or checksum mismatch for '+name);
}

function read(directory,expected){
 if(!lstatSync(directory).isDirectory())throw Error('Expected a module directory');
 const files={};
 for(const name of readdirSync(directory)){
  const path=join(directory,name);
  if(!expected.has(name)||!lstatSync(path).isFile())throw Error('Unexpected file '+name);
  const bytes=readFileSync(path);
  check(name,bytes,expected);
  files[name]=bytes.toString('utf8');
 }
 // Only six predecessor modules are required. Discarded wrappers are optional.
 for(const name of current.keys())if(!files[name])throw Error('Missing '+name);
 return files;
}

const [source,target,...extra]=process.argv.slice(2);
if(!source||!target||extra.length)throw Error('Usage: verify.mjs --check DIRECTORY | PREDECESSOR NEW_DIRECTORY');
if(source!=='--check'){
 const modules=manualModules(read(source,manifest('../group-storage/SHA256SUMS')));
 if(Object.keys(modules).length!==current.size)throw Error('Incomplete build');
 for(const [name,code] of Object.entries(modules))check(name,code,current);
 mkdirSync(target);
 for(const [name,code] of Object.entries(modules))writeFileSync(join(target,name),code,{flag:'wx'});
}
read(target,current);
console.log('Verified manual-only production modules.');
