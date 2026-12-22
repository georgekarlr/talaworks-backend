// Read-only SQL generator and offline comparison. Never connects to a database.
import {readFileSync} from 'node:fs';
import {isDeepStrictEqual} from 'node:util';
import {pathToFileURL} from 'node:url';

// Fixed projections only. Keep emails, tokens, case answers, file names,
// reasons and provider credentials out of both the query and its output.
const scopes={
 users:'id,is_anonymous,extract(epoch from banned_until),extract(epoch from deleted_at),extract(epoch from email_confirmed_at)',
 sessions:'id,user_id,extract(epoch from not_after)',
 principals:'id,state',
 identities:'id,principal_id,kind,status',
 organizations:'id,owner_id,status',
 memberships:'id,org_id,principal_id,status,can_create_groups',
 groups:'org_id,id,status,owner_id,revision',
 group_grants:'org_id,group_id,principal_id,preset',
 group_applicants:'org_id,group_id,principal_id',
 group_intake_settings:'org_id,group_id,eligibility_mode',
 data_submissions:'id,org_id,group_id,applicant_id,rule_version,revision,status,receipt_id,creation_key',
 data_case_events:'submission_id,revision,actor_id,state,extract(epoch from created_at)',
 data_case_workflow:'submission_id,state,decision,extract(epoch from closed_at)',
};
const reports={
 policy:'hosted-preflight',locks:'maintenance-preflight',installation:'maintenance-state',
 accounts:'account-preflight',catalog:'checkpoint-catalog',
};
const read=name=>readFileSync(new URL('../docs/sql/d2-output-'+name+'.sql',import.meta.url),'utf8').trim().replace(/;$/,'');

function projection([name,columns]){
 const schema=['users','sessions'].includes(name)?'auth':'tw_identity';
 // Hash fixed-width row digests in a deterministic order. A duplicate still
 // changes the aggregate. Empty relations get the digest of the empty string.
 return `'${name}',(select encode(sha256(convert_to(coalesce(string_agg(h,'' order by h collate "C"),''),'UTF8')),'hex')
  from (select encode(sha256(convert_to(jsonb_build_array(${columns})::text,'UTF8')),'hex') h
        from ${schema}.${name}) rows_for_digest)`;
}

export function checkpointSQL(){
 // All reports and selected rows share a single statement snapshot.
 const parts=Object.entries(reports).map(([key,name])=>`'${key}',(select to_jsonb(report) from (\n${read(name)}\n) report)`);
 return `select jsonb_build_object('format',1,'captured_ms',floor(extract(epoch from statement_timestamp())*1000)::bigint,
 ${parts.join(',\n ')},
 'scopes',jsonb_build_object(\n ${Object.entries(scopes).map(projection).join(',\n ')})) as checkpoint;`;
}

export function differences(before,after){
 const changed=[];
 for(const key of Object.keys(reports)){
  if(!isDeepStrictEqual(before[key],after[key]))changed.push(key);
 }
 for(const key of Object.keys(scopes)){
  if(before.scopes[key]!==after.scopes[key])changed.push(key);
 }
 return changed;
}

const reviewed=JSON.parse(readFileSync(new URL('./output-recovery-baseline.json',import.meta.url),'utf8'));

function exactKeys(value,keys){
 return value!==null && typeof value==='object' && !Array.isArray(value)
  && isDeepStrictEqual(Object.keys(value).sort(),[...keys].sort());
}

function validate(value){
 if(!exactKeys(value,[...Object.keys(reviewed),'captured_ms','scopes']) ||
    value.format!==1 || !Number.isSafeInteger(value.captured_ms) || value.captured_ms<=0 ||
    !exactKeys(value.scopes,Object.keys(scopes)) ||
    Object.values(value.scopes).some(v=>typeof v!=='string' || !/^[a-f0-9]{64}$/.test(v)))
  throw Error('Invalid or incomplete checkpoint');
}

export function verifySource(source){
 validate(source);
 const drift=Object.keys(reports).filter(key=>!isDeepStrictEqual(source[key],reviewed[key]));
 if(drift.length)throw Error('Source differs from the reviewed baseline in '+drift.join(', '));
}

export function compareSnapshots(source,restored){
 validate(source);
 validate(restored);
 if(restored.captured_ms<=source.captured_ms)throw Error('Expected a later independent observation');
 const changed=differences(source,restored);
 if(changed.length)throw Error('Review differences in '+changed.join(', '));
}

function load(path){
 try{return JSON.parse(readFileSync(path,'utf8'));}
 catch{throw Error('Cannot read checkpoint as a single JSON object');}
}

function main([mode,...paths]){
 if(mode==='--sql' && !paths.length)return console.log(checkpointSQL());
 if((mode==='--check' && paths.length===1) || (mode==='--compare' && paths.length===2)){
  const source=load(paths[0]);
  verifySource(source);
  if(paths.length===2)compareSnapshots(source,load(paths[1]));
  console.log(paths.length===2?'Selected checkpoint fields match.':'Source metadata matches the reviewed baseline.');
  console.log('Independent backup, restore and application evidence still required. No release authorization.');
  return;
 }
 throw Error('Use --sql, --check SOURCE or --compare SOURCE RESTORED');
}

if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
 try{main(process.argv.slice(2));}
 catch(error){console.error(error.message);process.exitCode=1;}
}
