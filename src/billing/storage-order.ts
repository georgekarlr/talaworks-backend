export type StorageOrder={kind:'database'|'files';units:number;extensionId:string|null};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function storageOrder(value:unknown):StorageOrder|null{
 if(!value||typeof value!=='object'||Array.isArray(value)||Object.keys(value).sort().join(',')!=='extensionId,kind,units')return null;
 const {kind,units,extensionId}=value as StorageOrder;
 if((kind!=='database'&&kind!=='files')||!Number.isSafeInteger(units)||units<1||units>(kind==='files'?1000:100000)||
  extensionId!==null&&(typeof extensionId!=='string'||!uuid.test(extensionId)))return null;
 return {kind,units,extensionId};
}

type Offer={database:number;files:number;revision:number;version:number;remainingDatabase:number;remainingFiles:number};
type Status={storageOffer?:Offer;storageExtensions?:Array<{extensionId:string;kind:string;units:number;endsAt:string}>};
export function matchesStorageQuote(status:Status,selection:StorageOrder,version:number,revision:number,amount:number){
 const offer=status.storageOffer;
 const {kind,units,extensionId}=selection;
 if(!offer||version!==offer.version||revision!==offer.revision||
    !Number.isSafeInteger(offer[kind])||offer[kind]*units!==amount)return false;
 if(extensionId===null)return units<=(kind==='database'?offer.remainingDatabase:offer.remainingFiles);
 const term=status.storageExtensions?.find(term=>term.extensionId===extensionId);
 return term?.kind===kind&&term.units===units&&Date.parse(term.endsAt)>Date.now();
}

// Payment verification stays available if the plan lapses. Do not reopen
// an unpaid provider session while capacity cannot be activated.
export function activeStorageBase(status:{receipts?:unknown;pending?:{storage?:{baseActive:boolean}}|null},now=Date.now()){
 const {receipts,pending}=status;
 if(pending?.storage&&pending.storage.baseActive!==true)return false;
 if(!Array.isArray(receipts))return false;
 const end=receipts[0]?.endsAt;
 return typeof end==='string'&&Date.parse(end)>now;
}
