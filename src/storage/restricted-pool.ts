import {createRequire} from 'node:module';
import type {TransferPool,TransactionConnection} from './transfer-repository.ts';
export type RestrictedPoolConfig={host:string;port:number;database:string;user:'tw_attachment_api_login'|'tw_attachment_cleanup_login';password:string;ca:string};
export type RestrictedPool=TransferPool&{end():Promise<void>};
type DriverPool={connect():Promise<{query(sql:string,params?:unknown[]):Promise<{rows:Record<string,unknown>[]}>;release(destroy?:boolean):void}>;end():Promise<void>;on(event:string,handler:()=>void):void};
// Fixed lockfile dependency; never load an operator-supplied module path.
// Construction does not open a connection until the first query/checkout.
export function createRestrictedPool(config:RestrictedPoolConfig):RestrictedPool{
 if(config.user!=='tw_attachment_api_login'&&config.user!=='tw_attachment_cleanup_login')throw Error('RESTRICTED_POOL_UNAVAILABLE');
 const require=createRequire(import.meta.url);
 if(require('pg/package.json').version!=='8.23.1')throw Error('RESTRICTED_POOL_UNAVAILABLE');
 const {Pool:PgPool}=require('pg') as {Pool:new(options:Record<string,unknown>)=>DriverPool};
 const pool=new PgPool({host:config.host,port:config.port,database:config.database,user:config.user,password:config.password,
  ssl:{ca:config.ca,rejectUnauthorized:true,servername:config.host},max:config.user==='tw_attachment_cleanup_login'?1:2,connectionTimeoutMillis:5000,idleTimeoutMillis:10000,
  statement_timeout:10000,query_timeout:12000,application_name:config.user==='tw_attachment_cleanup_login'?'talaworks_attachment_cleanup':'talaworks_attachment_api'});
 pool.on('error',()=>{ /* Never log provider credentials or SQL details. Next request must recheck. */ });
 return {async connect():Promise<TransactionConnection>{const c=await pool.connect();return {query:(sql,parameters)=>c.query(sql,parameters?[...parameters]:undefined),release:destroy=>c.release(destroy)};},end:()=>pool.end()};
}
