// Run the real intake entry under workerd. No network calls or live credentials.
import {readdirSync} from 'node:fs';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
if(import.meta.main){
  const {Miniflare}=await import('miniflare');
  await checkRoutes(Miniflare,process.argv[2]||'release');
}

export async function checkRoutes(Miniflare,dir,{entry='intake-entry.mjs',fixture,verify}={}){
  const origin='https://app.example.test';
  const api='https://talaworks-api.ceintelly.com/api/v1/';
  const database='https://fixture.supabase.co';
  const files=[entry,...readdirSync(dir).filter(n=>n.endsWith('.mjs')&&n!==entry)];
  const requests=[];
  let redirect=false;
  const mf=new Miniflare({
    compatibilityDate:'2026-07-30',
    compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],
    modules:files.map(n=>({type:'ESModule',path:dir+'/'+n})),
    bindings:{
      TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true',
      FRONTEND_ORIGIN:origin,SUPABASE_URL:database,SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
      TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',
      TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true'
    },
    ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12373',simple:{limit:20,period:60}}},
    outboundService:async req=>{
      requests.push(req.url);
      if(new URL(req.url).origin!==database)return new Response(null,{status:403});
      if(redirect)return Response.redirect('https://other.example.test/',307);
      const {p_input}=await req.json();
      const custom=fixture?.(req.url,p_input);
      if(custom)return custom;
      const {organizationId,groupId,groupRevision,submissionId}=p_input;
      if(req.url.endsWith('/tw_group_dashboard_v1'))return Response.json({organizationId,groupId,action:'read',revision:groupRevision,cases:[],privateMarker:'hidden'});
      if(req.url.endsWith('/tw_case_activity_v1'))return Response.json({organizationId,groupId,submissionId,revision:1,messages:[],visits:[],privateMarker:'hidden'});
      if(req.url.endsWith('/tw_connected_outcomes_v1'))return Response.json({organizationId,groupId,revision:1,version:1,links:[],privateMarker:'hidden'});
      if(submissionId)return Response.json({organizationId,groupId,submissionId,revision:1,ruleVersion:1,
        progress:{screen:'review'},definition:{format:'ordered-v1'},canRequest:false,corrections:0,superseded:false});
      return Response.json({organizationId,groupId,revision:groupRevision===undefined?2:0,policy:{mode:'always'},
        received:0,serverTime:Date.now(),groupRevision,definition:null});
    }
  });
  try{
    for(const [suffix,verb] of [['staff-output-pages','GET'],['staff-output-commands','POST'],['approval-output-pages','GET'],
      ['output-drafts/'+randomUUID()+'/output-reservations','POST'],['approval-outputs/'+randomUUID()+'/download','GET']]){
      const url=api+'data-submissions/'+randomUUID()+'/'+suffix;
      const preflight=await mf.dispatchFetch(url,{method:'OPTIONS',headers:{origin,'access-control-request-method':verb}});
      assert.equal(preflight.status,204);
      const denied=await mf.dispatchFetch(url,{method:verb,headers:{origin}});
      assert.equal(denied.status,401);
      assert.equal(requests.length,0);
    }
    console.log('PASS output route preflight and anonymous denial');
    for(const [path,rpc] of [['group-dashboard','tw_group_dashboard_v1'],['case-activity','tw_case_activity_v1'],['connected-outcomes','tw_connected_outcomes_v1'],['intake-policy','tw_intake_policy_v1'],['form-design','tw_form_design_v1'],['form-runtime','tw_form_runtime_v1']]){
      const input={action:path==='connected-outcomes'?'links':'read',organizationId:randomUUID(),groupId:randomUUID(),...(['case-activity','form-runtime'].includes(path)?{submissionId:randomUUID(),expectedRevision:1}:{}),...(['form-design','group-dashboard'].includes(path)?{groupRevision:2}:{})};
      for(redirect of [false,true]){
        requests.length=0;
        const response=await mf.dispatchFetch(api+path,{method:'POST',
          headers:{origin,'x-talaworks-contract':'2026-11-30.v1','content-type':'application/json',
            'cf-connecting-ip':'192.0.2.1',authorization:'Bearer '+randomUUID()},
          body:JSON.stringify(input)});
        assert.equal(response.status,redirect?503:200,path);
        assert.deepEqual(requests,[database+'/rest/v1/rpc/'+rpc]);
        const body=await response.json();
        if(redirect)assert.deepEqual(body,{error:'SERVICE_UNAVAILABLE'});
        else {assert.equal(body.groupId,input.groupId);assert.ok(!('privateMarker' in body));}
      }
      console.log('PASS',path,'read and redirect rejection');
    }
    redirect=false;
    requests.length=0;
    await verify?.({mf,origin,api,database,requests});
  }finally{await mf.dispose();}
}
