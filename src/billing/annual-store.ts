// These four named operations are the entire trusted database interface.
// A Worker may send only bound parameters. SQL never crosses the RPC boundary.
import {stepSql,settleSql,annualCheckoutStart} from './annual-payment-flow.ts';
import {ownerClaimSql,pageSql} from './annual-checkout-service.ts';

type Query=Parameters<typeof annualCheckoutStart>[1];
type Params=Parameters<Query>[1];
const commands={step:[stepSql,9],settle:[settleSql,8],claim:[ownerClaimSql,3],page:[pageSql,2]} as const;
type Operation=keyof typeof commands;
export type AnnualStore={annualOperation:(op:Operation,values:Params)=>ReturnType<Query>};
const denied=():never=>{throw Error('ANNUAL_STORE_UNAVAILABLE');};

// Compose inside the private database service only. Never publish this as
// an HTTP endpoint or use a browser, publishable or service-role credential.
export function annualStore(merchant:string,query:Query):AnnualStore{
  if(!merchant||typeof query!=='function')return denied();
  return {async annualOperation(op,values){
    if(!Object.hasOwn(commands,op)||!Array.isArray(values))return denied();
    const [sql,count]=commands[op];
    if(values.length!==count||values[op==='step'?6:op==='settle'?1:0]!==merchant||
       !values.every(v=>v===null||typeof v==='string'&&v.length<=200||Number.isSafeInteger(v)))return denied();
    if(op==='step'&&!['claim','resume','observe','finish'].includes(String(values[0])))return denied();
    try{return await query(sql,[...values]);}catch{return denied();}
  }};
}
export function privateAnnualQuery(store:AnnualStore):Query{
  return async(sql,values)=>{
    const op=(Object.keys(commands) as Operation[]).find(key=>commands[key][0]===sql);
    if(!op)return denied();
    return store.annualOperation(op,[...values]);
  };
}
