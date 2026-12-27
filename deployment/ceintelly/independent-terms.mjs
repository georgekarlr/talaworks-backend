const products=new Set(['TW_ANNUAL','TW_DATABASE','TW_STORAGE','TW_STAFF']);

// Inputs after authentication. Policy and eligible targets come from server reads only.
// The database checks the remaining window independently for each selected unit.
export function periodRequests(scope,selection,policy,eligible){
  const {action,sku,quantity,years,targets}=selection;
  if(!scope||policy.scope!==scope||policy.app!=='talaworks'||!products.has(sku)||policy.sku!==sku
    || ![policy.revision,policy.maxYears,policy.coverageYears,years,quantity].every(n=>Number.isSafeInteger(n)&&n>=1)
    || years>policy.maxYears||policy.maxYears>policy.coverageYears||policy.coverageYears>9999
    || !['new','extend'].includes(action)||!Array.isArray(targets)
    || (sku==='TW_ANNUAL'&&(quantity!==1||(action==='new'&&eligible.has('base'))))
    || targets.length!==(action==='new'?0:quantity)||new Set(targets).size!==targets.length)
      throw Error('Invalid selection');
  const limits={p_years:years,p_max:policy.maxYears,p_coverage:policy.coverageYears};
  if(action==='new')return [{target:null,count:quantity,p_through:null,p_anniversary:null,...limits}];
  return targets.map(id=>{
    const target=eligible.get(id);
    if(!id||!target||target.scope!==scope||target.sku!==sku
      ||(sku==='TW_ANNUAL'&&id!=='base')||!target.through||!Number.isFinite(Date.parse(target.through)))
      throw Error('Target unavailable');
    return {target:id,count:1,p_through:target.through,p_anniversary:target.anniversary,...limits};
  });
}
