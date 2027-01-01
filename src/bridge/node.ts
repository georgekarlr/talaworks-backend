import type {RequestListener} from 'node:http';
import {Readable} from 'node:stream';
import type {Database,Query} from './policy.ts';
import {https} from './policy.ts';
import type {Transport} from './partner.ts';

// A checked-out pg connection owns the entire transaction, including rollback.
export function postgres(pool:Query&{connect:()=>Promise<Query&{release:(destroy?:boolean)=>void}>}):Database{
  return {
    query:(sql,params)=>pool.query(sql,params),
    async transaction(run){
      const connection=await pool.connect();
      let discard=false;
      try{
        await connection.query('BEGIN');
        const result=await run(connection);
        await connection.query('COMMIT');
        return result;
      }catch(error){
        try{await connection.query('ROLLBACK');}catch{discard=true;}
        throw error;
      }finally{connection.release(discard);}
    }
  };
}

// Dedicated listener behind the host's TLS and request-size controls. Never use
// a forwarded host header to choose a deployment. No routes are mounted on import.
export function partnerListener(base:string,handle:Transport):RequestListener{
  const {origin}=https(base);
  return async(req,res)=>{
    const active=new AbortController();
    res.once('close',()=>{if(!res.writableFinished)active.abort();});
    try{
      const route=req.url;
      if(!route||!(route.startsWith('/bridge/v1/')||/^\/api\/v1\/organizations\/[0-9a-f-]+\/talabridge$/.test(route))||
         !['POST','GET','DELETE'].includes(req.method??'')||req.headers.cookie||new URL(origin+route).href!==origin+route){
        res.writeHead(404).end();return;
      }
      const headers=new Headers();
      for(const name of ['content-type','authorization','idempotency-key','x-talaworks-contract','origin']){
        const values=req.headersDistinct[name];
        if(values&&values.length!==1){res.writeHead(400).end();return;}
        if(values)headers.set(name,values[0]);
      }
      const body=req.method==='POST'?Readable.toWeb(req) as ReadableStream<Uint8Array>:undefined;
      const input=new Request(origin+req.url,{method:req.method,headers,signal:active.signal,body,duplex:'half'} as RequestInit);
      const response=await handle(input);
      if(active.signal.aborted)return;
      const bytes=await response.arrayBuffer();
      res.writeHead(response.status,Object.fromEntries(response.headers)).end(Buffer.from(bytes));
    }catch{
      if(!res.headersSent)res.writeHead(503,{'cache-control':'no-store'});
      res.end();
    }
  };
}
