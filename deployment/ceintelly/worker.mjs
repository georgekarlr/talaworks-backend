// Package beside the unchanged production intake entry and its six dependencies.
import api from './intake-entry.mjs';
import checkout from './tala.mjs';
export {compatibilityBaseDispatch} from './intake-entry.mjs';

const scoped = env => ({
  ORDERS: env.CEINTELLY_ORDERS,
  SUPABASE_PUBLISHABLE_KEY: env.SUPABASE_PUBLISHABLE_KEY,
  TW_TOKEN: env.TW_TOKEN,
  BILLING_PROFILES:env.BILLING_PROFILES,
  DRAIN: env.CEINTELLY_DRAIN
});

export default {
  fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.hostname !== 'talaworks.ceintelly.com') return api.fetch(request, env, ctx);
    if (url.pathname !== '/ceintelly-qrph') return new Response(null, {status:404});
    return checkout.fetch(request, {
      ...scoped(env),
      API: {fetch: localRequest => api.fetch(localRequest, env, ctx)}
    });
  },
  scheduled(controller, env) {
    return checkout.scheduled(controller, scoped(env));
  }
};
