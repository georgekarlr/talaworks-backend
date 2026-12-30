import {test} from 'node:test';
import assert from 'node:assert/strict';
import {receiptTimingPhase,receiptTimingRule as rule} from './receipt-delivery.mjs';

test('publish one response rule without replacing other zone rules',()=>{
  const phase=receiptTimingPhase([{kind:'zone',phase:'http_ratelimit'}]);
  assert.equal(phase.phase,'http_response_headers_transform');
  assert.deepEqual(phase.rules,[rule]);
  assert.throws(()=>receiptTimingPhase([phase]),/Review/);
});

test('only the approved app can read receipt timing and no payload headers change',()=>{
  const origin='https://talaworks.ceintelly.com';
  const h=rule.action_parameters.headers;
  assert.equal(rule.action,'rewrite');
  assert.deepEqual(Object.keys(h).sort(),['server-timing','timing-allow-origin']);
  assert.deepEqual(h['timing-allow-origin'],{operation:'set',value:origin});
  assert.equal(h['server-timing'].operation,'add');
  assert.doesNotMatch(h['server-timing'].expression,/http\.|headers|ip\.|cookie/);
  assert.match(h['server-timing'].expression,/cf\.timings\.edge_msec/);
  for(const required of ['http.host eq "talaworks-api.ceintelly.com"','http.request.uri.query eq ""',
      'http.request.headers["origin"][0] eq "'+origin+'"','http.response.code eq 200',
      'http.response.headers["access-control-allow-origin"][0] eq "'+origin+'"',
      'starts_with(http.response.headers["cache-control"][0], "no-store")'])
    assert.ok(rule.expression.includes(required+' and '));
  assert.match(rule.expression,/POST.*auth\/device\/refresh.*x-talaworks-restore-ms.* or .*GET.*organizations\/.*data-received.*x-talaworks-receipt.*detail-v1;ms=/);
  assert.equal(rule.expression.split(' or ').length,2);
});
