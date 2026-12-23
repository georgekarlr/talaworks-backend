import {storageOrder,matchesStorageQuote,activeStorageBase} from '../billing/storage-order.ts';
import {qrPhMinimumCentavos} from '../billing/qrph.ts';
import {ApiError} from './gateway.ts';
import type {OnlineGateway} from './gateway.ts';
import type {OwnerCheckout} from '../billing/annual-checkout-service.ts';

export function bindCheckout(service:OwnerCheckout|undefined){
 return service ? checkoutCommand.bind(undefined,service) : undefined;
}

const valid=(value:unknown):value is number=>typeof value==='number'&&Number.isSafeInteger(value)&&value>0;
export async function checkoutCommand(service:OwnerCheckout,gateway:OnlineGateway,token:string,
  organizationId:string,body:Record<string,unknown>,signal:AbortSignal){
  const {action,amount,version,revision,started,lastInvoice}=body;
  const keys=Object.keys(body).sort().join(',');
  if(!valid(amount)||(action==='start'&&amount<qrPhMinimumCentavos))throw new ApiError(400,'INVALID_REQUEST');
  const storage=action==='start'&&keys==='action,amount,lastInvoice,revision,storage,version'&&service.storageAvailable?
    storageOrder(body.storage):null;
  const command=action==='start'&&(keys==='action,amount,lastInvoice,revision,version'||storage!==null)&&
    (lastInvoice===null||typeof lastInvoice==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(lastInvoice))&&valid(version)&&valid(revision)&&
    version<=2147483647&&revision<=2147483646?{action,amount,revision,version,lastInvoice,...(storage?{storage}:{})} as const:
    (action==='check'||action==='resume')&&keys==='action,amount,started'&&typeof started==='string'&&
    started.length<=40&&Number.isFinite(Date.parse(started))?{action,amount,started} as const:null;
  if(!command)throw new ApiError(400,'INVALID_REQUEST');
  const {principalId}=await gateway.verifiedTransferActor(token);
  // The authenticated status RPC enforces active organization ownership.
  const status=await gateway.rpc('tw_c2_annual_payment_status',token,{p_org:organizationId});
  if(status?.organizationId!==organizationId||status.currency!=='PHP')throw new ApiError(403,'ACCESS_DENIED');
  // A late payment on a retired order blocks every checkout command.
  // The owner status GET and independent background reconciliation stay available.
  if(status.paymentReview)throw new ApiError(409,'CONFLICT_REFRESH_AND_RETRY');
  if(command.action==='start'&&storage){
    if(!activeStorageBase(status)||!lastInvoice||status.receipts[0]?.invoiceId!==lastInvoice||status.pending!==null||
      !matchesStorageQuote(status,storage,command.version,command.revision,amount))throw new ApiError(409,'CONFLICT_REFRESH_AND_RETRY');
  }else if(command.action==='start'){
    const review=await gateway.rpc('tw_c2_php_review',token,{p_org:organizationId,
      p_version:null,p_revision:null,p_staff:null,p_db:null,p_tb:null});
    // A tab opened before a payment was recorded cannot submit it as a new renewal.
    if(!Array.isArray(status.receipts)||(status.receipts[0]?.invoiceId??null)!==lastInvoice||
      status.pending!==null||review?.organizationId!==organizationId||review.currency!=='PHP'||
      review.months!==12||!review.savedAt||review.revision!==command.revision||review.version!==command.version||
      review.savedVersion!==command.version||review.annualMinor!==amount)throw new ApiError(409,'CONFLICT_REFRESH_AND_RETRY');
    // Give the owner a refreshable conflict before creating a checkout.
    // The database still checks the active package under the organization lock.
    const last=status.receipts[0];
    if(last){
      const end=typeof last.endsAt==='string'?Date.parse(last.endsAt):NaN;
      if(!Number.isFinite(end)||end>Date.now()&&(
        last.staffSeats!==review.staffSeats||last.databaseGb!==review.additionalDatabaseGb||
        last.fileTb!==review.managedStorageTb))throw new ApiError(409,'CONFLICT_REFRESH_AND_RETRY');
    }
  }else if(command.action==='resume'&&status.pending?.storage&&(!service.storageAvailable||!activeStorageBase(status))){
    throw new ApiError(503,'SERVICE_UNAVAILABLE');
  }else if(status.pending?.started!==command.started||status.pending.amount!==amount){
    throw new ApiError(409,'CONFLICT_REFRESH_AND_RETRY');
  }
  try{return await service.execute({organizationId,principalId},command,signal);}
  catch{throw new ApiError(503,'SERVICE_UNAVAILABLE');}
}
