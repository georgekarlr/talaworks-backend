import {profileRequest,staffProfileRequest} from './account-request.mjs';
import {deviceReceipt} from './receipt-stream.mjs';
import {withNavigationPreflight} from './navigation-preflight.mjs';
import {directoryRequest} from './service-directory.mjs';
import {submissionListResponse} from './submission-list.mjs';
import {transport} from './subscription-transport.mjs';
export {StudyDelivery} from './subscription-transport.mjs';
import {connect} from 'cloudflare:sockets';
import {runMail} from './mail.mjs';
import {runRetention} from './retention.mjs';
import * as retentionStorage from './intake-entry.mjs';
// Package beside the unchanged production intake entry and its six dependencies.
import api from './intake-entry.mjs';
import checkout from './tala.mjs';
export {compatibilityBaseDispatch} from './intake-entry.mjs';

const scoped = env => ({
  NOTICE: transport(env,'talaworks'),
  ORDERS: env.CEINTELLY_ORDERS,
  SUPABASE_PUBLISHABLE_KEY: env.SUPABASE_PUBLISHABLE_KEY,
  TW_TOKEN: env.TW_TOKEN,
  BILLING_PROFILES:env.BILLING_PROFILES,
  DRAIN: env.CEINTELLY_DRAIN
});

export default {
  fetch: withNavigationPreflight((request, env, ctx) => {
    const url = new URL(request.url);
    if (url.pathname === '/api/v1/organization-staff') return staffProfileRequest(request,env);
    if (url.pathname === '/api/v1/citizen-profile') return profileRequest(request,env);
    if (url.pathname === '/api/v1/service-directory') return directoryRequest(request,env);
    if (url.hostname !== 'talaworks.ceintelly.com') {
      const dispatch=read=>submissionListResponse(read, new URL(read.url).pathname,
        (forward=read) => api.fetch(forward, env, ctx));
      if (request.method === 'POST' && url.pathname === '/api/v1/auth/device/refresh')
        return deviceReceipt(request,env,dispatch);
      return dispatch(request);
    }
    if (url.pathname !== '/ceintelly-qrph') return new Response(null, {status:404});
    return checkout.fetch(request, {
      ...scoped(env),
      API: {fetch: localRequest => api.fetch(localRequest, env, ctx)}
    });
  }),
  scheduled(controller, env, ctx) {
    ctx.waitUntil(runMail(env,connect).catch(()=>console.error('Mail delivery unavailable')));
    ctx.waitUntil(runRetention(env, retentionStorage).catch(() => console.error('Retention check failed')));
    return checkout.scheduled(controller, scoped(env));
  }
};
