// Run the backend's actual application, review, assignment and output functions in a separate database.
import {randomUUID as id} from 'node:crypto';
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
import {approvalFixture} from '../scripts/check-approval-journey.mjs';

const sql=name=>readFileSync(new URL('../docs/sql/'+name+'.sql',import.meta.url),'utf8');
function section(name,start,end){
  const text=sql(name),i=text.indexOf(start),j=text.indexOf(end,i);
  assert.ok(i>=0&&j>i,name);
  return text.slice(i,j);
}

export async function nativeFixture(database){
  const f=await approvalFixture(null,1,database);
  const {db,org,group,processor,approver,applicant,owner}=f;
  try{
    await db.exec(`begin;
      create schema tw_billing_private; create schema tw_attachment_http_private;
      create function tw_identity.runtime_destination_configured(uuid) returns boolean language sql as $$
        select tw_identity.runtime_destination_registered($1) $$;
      ${section('d2-output-visibility-candidate','create function tw_identity.service_output_read_target','-- Staff-only management')}
      alter table tw_identity.groups add primary key(org_id,id);
      alter table tw_identity.intake_rule_versions add unique(org_id,group_id,version);
      create function tw_billing_private.annual_term_v1(uuid) returns int language sql as $$select 1$$;
      create function tw_identity.intake_allows_v1(uuid,uuid) returns boolean language sql as $$select true$$;
      create function tw_identity.require_file_lifecycle() returns void language sql as $$select$$;
      create table tw_identity.form_design_v1(org_id uuid,group_id uuid,revision int,definition jsonb);
      create table tw_identity.attachment_rule_versions(org_id uuid,group_id uuid,rule_version int,slots jsonb,mode text,destination_id uuid);
      create table tw_identity.group_attachment_plans(org_id uuid,group_id uuid,mode text,slots jsonb,destination_id uuid);
      create table tw_identity.committed_attachments(reservation_id uuid);
      alter table tw_identity.attachment_reservations add id uuid,add submission_id uuid,add slot_id uuid,add cleanup_requested_at timestamptz;
      alter table tw_identity.attachment_destinations add mode text;
      alter table tw_identity.data_case_workflow add constraint data_case_workflow_check check(true);
      alter table tw_identity.data_submissions add replaces_id uuid;
      alter table tw_identity.audit add subject_principal_id uuid,add created_at timestamptz default clock_timestamp();
      ${sql('interactive-runtime')}
      ${sql('connected-outcomes')}
      ${sql('stage-activity')}
      create function tw_identity.database_quota_scope_v1() returns void language plpgsql as $$begin perform 'stage_limits_v1','group_takeover_v1';end$$;
      create function tw_identity.account_database_quota_v1() returns trigger language plpgsql as $$begin perform 'stage_limits_v1','group_takeover_v1';return null;end$$;
      create function tw_identity.deny_unmetered_database_truncate_v1() returns trigger language plpgsql as $$begin return null;end$$;
      ${section('group-dashboard','create table tw_identity.live_revisions','create function pg_temp.tw_patch')}
      ${section('group-dashboard','create function tw_identity.takeover_ready','create function public.tw_group_dashboard')}
      ${section('stage-permissions','create table tw_identity.stage_limits','-- Traverse only')}
      ${section('stage-permissions','create function pg_temp.restrict_stage','select pg_temp.restrict_stage(')}
      ${sql('stage-permissions').slice(sql('stage-permissions').indexOf("select pg_temp.restrict_stage('group_dashboard_v1'"))}
      ${sql('submission-workspace')}
      ${sql('queue-session')}
      ${section('staff-workload','create function tw_identity.routing_member_v1','create function tw_identity.active_cover_v1')}
      ${section('assignment-follow-up','create function tw_identity.claim_on_review_v1','-- Current conditions')}
      commit;`);
    const screen=id(),reference=id(),marker='68a36f58-301a-4aed-a709-1b85ab82dd30';
    const definition={format:'ordered-v1',forms:[{id:screen,stage:id(),title:'Records request',instructions:'',
      items:[{id:reference,kind:'short_text',label:'Reference',help:'',required:true,choices:[]}],rules:[],fallback:'review',
      outcome:{role:'Approver',independent:true,delivery:'required_files',next:'finish',message:'Approved'}}]};
    for(const person of [processor,approver,owner]){
      await f.query("insert into tw_identity.principals values($1,'active')",[person]);
      await f.query("insert into auth.users values($1,now(),false,$2,null)",[person,person+'@example.invalid']);
    }
    await f.query('insert into tw_identity.form_design_v1 values($1,$2,1,$3)',[org,group,JSON.stringify(definition)]);
    await f.query('update tw_identity.group_intake_settings set metadata_fields=$1',[JSON.stringify([
      {id:marker,type:'long_text',label:'Interactive application · v1',required:true}])]);
    await f.publish(owner,{p_revision:1,p_repeat:'after_closure',p_policy:'required_files',p_destination:f.destination,
      p_slots:f.slots,p_ack:true,p_confirm:true});
    await f.transition(owner,2,'open',true);
    const draft=await f.createDraft(1);
    await db.transaction(async tx=>{
      await tx.query("select set_config('fixture.actor',$1,true)",[applicant]);
      await tx.query("select tw_identity.flow_command_v1($1)",[JSON.stringify({organizationId:org,groupId:group,
        submissionId:draft.submissionId,expectedRevision:draft.revision,screen,action:'save',answers:{[reference]:'OLD-1'}})]);
    });
    return Object.assign(f,{screen,reference});
  }catch(error){await db.close();throw error;}
}
