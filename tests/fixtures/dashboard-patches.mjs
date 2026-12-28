// Reuse just the dashboard changes in the integrated fixture. Other procedures
// (and all data) are provided independently by that fixture.
export function dashboardPatches(sql,helper,terminator='$new$);'){
 const start='create function pg_temp.'+helper+'(';
 const call='select pg_temp.'+helper+'(';
 const target=helper==='followup_patch'?'tw_identity.group_dashboard_v1(jsonb)':'group_dashboard_v1';
 const begin=sql.indexOf(start),end=sql.indexOf('end $$;',begin);
 if(begin<0||end<0)throw Error('Missing patch helper '+helper);
 const patches=sql.split(call).slice(1).filter(body=>body.startsWith("'"+target+"',"));
 if(!patches.length)throw Error('No dashboard changes for '+helper);
 return [sql.slice(begin,end+7),...patches.map(body=>{
  const stop=body.indexOf(terminator);
  if(stop<0)throw Error('Incomplete patch for '+helper);
  return call+body.slice(0,stop+terminator.length);
 })].join('\n');
}
