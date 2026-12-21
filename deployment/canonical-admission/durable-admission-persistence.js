// Unregistered SQLite Durable Object transaction port. No class export,
// bootstrap, namespace binding, network endpoint or production configuration.
// Storage is exclusively the trusted authority's private storage.
const fail=()=>{throw Error('ADMISSION_AUTHORITY_UNAVAILABLE');};
const max=32768;
export function durableAdmissionPersistence(storage){
 if(typeof storage?.transactionSync!=='function'||typeof storage?.sync!=='function'||typeof storage?.sql?.exec!=='function')return fail();
 return Object.freeze({
  async transaction(work){
   try{
    // Exactly one synchronous transaction; no retries, no external I/O.
    storage.transactionSync(()=>{
     let reads=0,writes=0,open=true;
     const tx=Object.freeze({
      read(){
       if(!open||++reads!==1||writes!==0)return fail();
       const rows=storage.sql.exec('SELECT value FROM admission WHERE id=1').toArray();
       if(rows.length!==1||typeof rows[0].value!=='string')return fail();
       return rows[0].value;
      },
      write(value){
       if(!open||reads!==1||++writes!==1||typeof value!=='string'||value.length>max||new TextEncoder().encode(value).length>max)return fail();
       const rows=storage.sql.exec('UPDATE admission SET value=? WHERE id=1 RETURNING id',value).toArray();
       if(rows.length!==1||rows[0].id!==1)return fail();
      }
     });
     try{
      const outcome=work(tx);
      if(outcome!==undefined||reads!==1||writes!==1)return fail();
     }finally{open=false;}
    });
    // Wait for pending writes before acknowledging a grant. If this throws,
    // the outcome is uncertain, not an invitation to repeat the transition.
    await storage.sync();
   }catch{return fail();}
  }
 });
}
