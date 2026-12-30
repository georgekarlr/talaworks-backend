// Response transform for the ceintelly.com zone, outside the Worker graph.
// Only the two negotiated success responses carry the matching markers.
const origin='https://talaworks.ceintelly.com';
const session='(http.request.method eq "POST" and http.request.uri.path eq "/api/v1/auth/device/refresh" and len(http.response.headers["x-talaworks-restore-ms"][0]) gt 0)';
const selection='(http.request.method eq "GET" and starts_with(http.request.uri.path, "/api/v1/organizations/") and ends_with(http.request.uri.path, "/data-received") and starts_with(http.response.headers["x-talaworks-receipt"][0], "detail-v1;ms="))';

export const receiptTimingRule={
  ref:'talaworks_receipt_delivery_v1',
  description:'TalaWorks receipt response timings for the signed-in app',
  enabled:true,
  expression:[
    'http.host eq "talaworks-api.ceintelly.com"',
    'http.request.uri.query eq ""',
    'http.request.headers["origin"][0] eq "'+origin+'"',
    'http.response.code eq 200',
    'http.response.headers["access-control-allow-origin"][0] eq "'+origin+'"',
    'starts_with(http.response.headers["cache-control"][0], "no-store")',
    '('+session+' or '+selection+')'
  ].join(' and '),
  action:'rewrite',
  action_parameters:{headers:{
    'timing-allow-origin':{operation:'set',value:origin},
    'server-timing':{operation:'add',expression:'concat("tw-edge;dur=", to_string(cf.timings.edge_msec), ", tw-worker;dur=", to_string(cf.timings.worker_msec), ", tw-origin;dur=", to_string(cf.timings.origin_ttfb_msec))'}
  }}
};

// Create only when this phase is empty. Never replace a shared ruleset.
export function receiptTimingPhase(rulesets){
  const phase='http_response_headers_transform';
  if(rulesets.some(r=>r.kind==='zone'&&r.phase===phase))
    throw Error('Review the current response rules before adding a rule.');
  return {name:'Response header transforms',kind:'zone',phase,rules:[receiptTimingRule]};
}
