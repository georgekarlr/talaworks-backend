import {BridgeError,conflict,invalid,one,uuid,type Database,type Query} from './policy.ts';
import type {ResolveNative,View} from './applications.ts';

// The host must bind every native read and mutation for an operation to tx.
// A normal HTTP lifecycle cannot participate and remains in manual recovery.
export type NativeTransactions={database:Database;bind:(tx:Query)=>ResolveNative};
export type Intent={operation:string;fingerprint:string;application:string;receipt:string|null;
  completed_at:string|null;grant_id:string|null;native_atomic:boolean};
type Evidence={application:string;fingerprint:string;receipt:string|null;revision:string|number};
export const selectIntent='operation,fingerprint,application,receipt,completed_at,grant_id,native_atomic';
const uncertain=():never=>{throw new BridgeError(503,'unconfirmed');};

async function evidence(tx:Query,entry:Intent){
  const row=await one<Evidence>(tx,`SELECT application,fingerprint,receipt,revision
    FROM talabridge_native.confirmations WHERE operation=$1`,[entry.operation]);
  if(row&&(row.fingerprint!==entry.fingerprint||row.application!==entry.application))conflict();
  return row;
}

// A single atomic UPDATE wins between the response path, retries and workers.
// An outbox insert failure rolls back this UPDATE. No input values are retained.
export async function confirm(db:Database,entry:Intent,result:Pick<Evidence,'receipt'|'revision'>,at:number){
  return db.transaction(async tx=>{
    const won=await one<{action:string;grant_id:string}>(tx,`UPDATE talabridge.commands
      SET completed_at=$2,receipt=$3 WHERE operation=$1 AND completed_at IS NULL AND fingerprint=$4
      RETURNING action,grant_id`,[entry.operation,at,result.receipt,entry.fingerprint]);
    if(!won)return false;
    await tx.query(`INSERT INTO talabridge.events(id,grant_id,application,action,revision,created_at,next_at)
      SELECT $1,g.id,$2,$3,$4,$5,$5 FROM talabridge.grants g WHERE g.id=$6 AND 'events'=ANY(g.permissions)`,
      [entry.operation,entry.application,won.action,result.revision,at,won.grant_id]);
    return true;
  });
}

export async function commitNative(atomic:NativeTransactions,entry:Intent,
    dispatch:(resolve:ResolveNative)=>Promise<View>){
  if(!entry.native_atomic||!entry.grant_id)uncertain();
  return atomic.database.transaction(async tx=>{
    // The lock also covers the interval before the first confirmation exists.
    await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1::text,0))',[entry.operation]);
    const prior=await evidence(tx,entry);
    if(prior)return prior;
    const view=await dispatch(atomic.bind(tx));
    if(view.submissionId!==entry.application||!Number.isSafeInteger(view.revision)||view.revision<1)conflict();
    const params=[entry.operation,entry.application,entry.fingerprint,view.receiptId,view.revision];
    await tx.query(`INSERT INTO talabridge_native.confirmations(operation,application,fingerprint,receipt,revision)
      VALUES($1,$2,$3,$4,$5)`,params);
    return {receipt:view.receiptId,revision:view.revision};
  });
}

export async function resume(db:Database,native:Query,entry:Intent,now:()=>number){
  if(!entry.native_atomic||!entry.grant_id)return false;
  const proof=await evidence(native,entry);
  if(!proof)return false;
  return await confirm(db,entry,proof,now())?'confirmed':'already';
}

// Scan a bounded page without replaying native writes or impersonating a user.
// Continue with the returned cursor, then restart at the beginning on the next sweep.
export async function recoverPending(db:Database,native:Query,options:{
  after?:string;limit?:number;now?:()=>number
}={}){
  const {after,limit=50,now=Date.now}=options;
  if((after!==undefined&&!uuid(after))||!Number.isSafeInteger(limit)||limit<1||limit>200)invalid();
  const {rows}=await db.query<Intent>(`SELECT `+selectIntent+` FROM talabridge.commands
    WHERE native_atomic AND completed_at IS NULL AND ($1::uuid IS NULL OR operation>$1)
    ORDER BY operation LIMIT $2`,[after??null,limit]);
  let confirmed=0,pending=0;
  for(const row of rows){
    const result=await resume(db,native,row,now);
    if(result==='confirmed')confirmed++;
    if(!result)pending++;
  }
  return {checked:rows.length,confirmed,pending,
    after:rows.length===limit?rows.at(-1)?.operation:undefined};
}
