// Read-only organization detail boundary. Preserve the existing authorized
// RPC envelope; capacity is optional until server accounting is installed.
import {validManagedFiles} from './managed-file-capacity.ts';
import {ApiError} from './gateway.ts';
import {organizationDatabasePlan,MAX_ADDITIONAL_DATABASE_GB} from '../domain/database-capacity.ts';

const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const record=(value:unknown):value is Record<string,unknown>=>value!==null&&typeof value==='object'&&!Array.isArray(value);
const whole=(value:unknown):value is number=>typeof value==='number'&&Number.isSafeInteger(value)&&value>=0;
const keys='additionalGb,availableBytes,enforcementEnabled,extensionMonthlyCents,includedGb,limitBytes,measurementVersion,organizationId,reservedBytes,usedBytes';

export function projectOrganizationDetail(raw:unknown,expectedId:string){
 if(!record(raw)||!record(raw.organization)||raw.organization.organizationId!==expectedId.toLowerCase()||!record(raw.permissions))return fail();
 if(Object.hasOwn(raw,'managedFiles')&&(raw.permissions.isActiveOwner!==true||
    raw.organization.status!=='active'||!validManagedFiles(raw.managedFiles,raw.organization)))return fail();
 if(!Object.hasOwn(raw,'databaseCapacity'))return raw;
 const value=raw.databaseCapacity;
 if(raw.permissions.isActiveOwner!==true||raw.organization.status!=='active'||!record(value)||
  Object.keys(value).sort().join(',')!==keys||value.organizationId!==raw.organization.organizationId||
  value.measurementVersion!=='logical-json-v1'||!whole(value.usedBytes)||!whole(value.reservedBytes)||
  !Number.isSafeInteger(value.usedBytes+value.reservedBytes)||typeof value.enforcementEnabled!=='boolean')return fail();
 if(value.additionalGb===null){
  const subscription=raw.organization.subscription;
  const expired=record(subscription)&&subscription.access==='expired';
  if(value.includedGb!==null||value.extensionMonthlyCents!==null||value.limitBytes!==null||value.availableBytes!==null||(value.enforcementEnabled&&!expired))return fail();
 }else{
  if(!whole(value.additionalGb)||value.additionalGb>MAX_ADDITIONAL_DATABASE_GB)return fail();
  const plan=organizationDatabasePlan(value.additionalGb);
  if(value.includedGb!==plan.includedGb||value.extensionMonthlyCents!==plan.monthlyExtensionCents||
   value.limitBytes!==plan.limitBytes||value.availableBytes!==Math.max(0,plan.limitBytes-value.usedBytes-value.reservedBytes))return fail();
 }
 return {...raw,databaseCapacity:{
  organizationId:value.organizationId,measurementVersion:value.measurementVersion,
  includedGb:value.includedGb,additionalGb:value.additionalGb,extensionMonthlyCents:value.extensionMonthlyCents,
  limitBytes:value.limitBytes,usedBytes:value.usedBytes,reservedBytes:value.reservedBytes,
  availableBytes:value.availableBytes,enforcementEnabled:value.enforcementEnabled
 }};
}
