import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {projectOrganizationDetail} from '../src/http/organization-detail.ts';

const organizationId=randomUUID();
const organization={organizationId,status:'active',subscription:{access:'active',fileBytes:1000000000}};
const permissions={isActiveOwner:true};
const row={groupId:randomUUID(),name:'Records',status:'active',stage:'checked',allocatedBytes:'600',chargedBytes:'100'};
const meter={organizationId,activeGroups:1,pausedGroups:1,assignedGroups:1,checkedGroups:1,verifiedGroups:0,
 filePolicy:true,allocatedBytes:'800',chargedBytes:'100',limitBytes:1000000000,groups:[row]};
const detail={organization,permissions,managedFiles:meter};
const project=(value:unknown)=>projectOrganizationDetail(value,organizationId);
const unavailable={message:'SERVICE_UNAVAILABLE'};

test('expired owner keeps usage and enforcement without a stale allowance',()=>{
 const databaseCapacity={organizationId,measurementVersion:'logical-json-v1',enforcementEnabled:true,
  usedBytes:90,reservedBytes:10,includedGb:null,additionalGb:null,limitBytes:null,availableBytes:null,extensionMonthlyCents:null};
 const expired={organization:{...organization,subscription:{access:'expired'}},permissions,databaseCapacity};
 assert.deepEqual(project(expired),expired);
 for(const access of ['active','unsubscribed','seat_required']){
  assert.throws(()=>project({...expired,organization:{...organization,subscription:{access}}}),unavailable);
 }
 assert.throws(()=>project({...expired,databaseCapacity:{...databaseCapacity,availableBytes:0}}),unavailable);
});

test('file capacity is restricted to the selected active owner even without a database meter',()=>{
 assert.deepEqual(project(detail),detail);
 for(const change of [{permissions:{isActiveOwner:false}},{organization:{...organization,status:'archived'}},
  {organization:{...organization,subscription:{access:'expired'}}},
  {managedFiles:{...meter,organizationId:randomUUID()}},{managedFiles:{...meter,limitBytes:1}},
  {managedFiles:{...meter,bucketId:'hidden'}},{managedFiles:{...meter,groups:[{...row,fingerprint:'hidden'}]}}]){
  assert.throws(()=>project({...detail,...change}),unavailable);
 }
});

test('visible rows fit individual stages and aggregate bytes even with hidden and paused groups',()=>{
 const paused={...row,groupId:randomUUID(),status:'paused',stage:'activated',allocatedBytes:'200',chargedBytes:'0'};
 const valid={...detail,managedFiles:{...meter,groups:[row,paused]}};
 assert.deepEqual(project(valid),valid);
 for(const change of [{verifiedGroups:1},{checkedGroups:0},{groups:[{...row,stage:'assigned'}]},
  {groups:[{...row,stage:'unassigned',allocatedBytes:'0',chargedBytes:'0'}]},
  {groups:[row,{...paused,groupId:row.groupId}]},{groups:[row,{...paused,allocatedBytes:'201'}]},
  {groups:[{...row,chargedBytes:'1.5'}]},{groups:[{...row,stage:'unknown'}]}]){
  assert.throws(()=>project({...detail,managedFiles:{...meter,...change}}),unavailable);
 }
});
