import test from 'node:test';
import assert from 'node:assert/strict';
import {attachmentRuntimeConfig} from '../src/storage/attachment-runtime-config.ts';
const id='10000000-0000-4000-8000-000000000001';
const env={TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true',TALAWORKS_ATTACHMENT_RUNTIME_REVIEWED:'true',TALAWORKS_GROUP_DIRECTORY_ENABLED:'true',TALAWORKS_GROUP_INTAKE_SETTINGS_ENABLED:'true',TALAWORKS_DATA_INTAKE_ENABLED:'true',TALAWORKS_DATA_PROCESSING_ENABLED:'true',TALAWORKS_ATTACHMENT_PLANNING_ENABLED:'true',SUPABASE_URL:'https://abcdefghijklmnopqrst.supabase.co',SUPABASE_PUBLISHABLE_KEY:'fixture',TALAWORKS_ATTACHMENT_DB_PASSWORD_FILE:'password',TALAWORKS_ATTACHMENT_DB_CA_FILE:'ca',TALAWORKS_SCANNER_TOKEN_FILE:'token',TALAWORKS_ATTACHMENT_DESTINATIONS_FILE:'destinations'};
const store={destinationId:id,accountId:'managed-account',bucketId:'bucket',keyId:'fixture-key',prefix:'fixture/',applicationKey:'a'.repeat(32)};
function read(path:string){const values:Record<string,string>={password:'a'.repeat(32),ca:'-----BEGIN CERTIFICATE-----',token:'b'.repeat(43),destinations:JSON.stringify([store])};if(!(path in values))throw Error();return values[path];}
test('disabled default performs no secret reads',()=>{assert.equal(attachmentRuntimeConfig({},()=>{throw Error();}),null);});
test('reviewed explicit configuration binds direct host and dedicated role',()=>{
 const c=attachmentRuntimeConfig(env,read)!;assert.equal(c.host,'db.abcdefghijklmnopqrst.supabase.co');assert.equal(c.user,'tw_attachment_api_login');assert.equal(c.port,5432);assert.equal(c.stores[0].destinationId,id);
});
test('invalid review, foreign host, duplicate destination and arbitrary endpoint rejected',()=>{
 for(const patch of [{TALAWORKS_ATTACHMENT_RUNTIME_REVIEWED:'false'},{SUPABASE_URL:'https://other.invalid'},{TALAWORKS_DATA_INTAKE_ENABLED:'false'},{TALAWORKS_SCANNER_PORT:'0'}])assert.throws(()=>attachmentRuntimeConfig({...env,...patch},read));
 for(const stores of [[store,store],[{...store,accountId:undefined}],[{...store,endpoint:'https://example.invalid'}]])assert.throws(()=>attachmentRuntimeConfig(env,p=>p==='destinations'?JSON.stringify(stores):read(p)));
});
