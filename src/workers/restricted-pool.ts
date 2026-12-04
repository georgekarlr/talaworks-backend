import {Client} from 'pg';
import {createWorkerRequestPool} from './request-pool.ts';
import type {RestrictedPoolConfig} from '../storage/restricted-pool.ts';
// Static import for Worker bundling; package-lock pins pg 8.23.1.
// Do not instantiate this module's client outside the request invocation.
export function createWorkerRestrictedPool(config:RestrictedPoolConfig){
 return createWorkerRequestPool(config,options=>new Client(options));
}
