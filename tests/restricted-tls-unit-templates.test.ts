import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const read=(mode:string)=>readFileSync(new URL('../ops/systemd/talaworks-'+mode+'-tls-probe.service',import.meta.url),'utf8');
test('TLS probe units are independent explicit one-shot services with only matching credential mounts',()=>{
 for(const mode of ['api','cleanup']){
  const source=read(mode),lines=source.split('\n'),prefix=mode==='api'?'TALAWORKS_ATTACHMENT_DB':'TALAWORKS_CLEANUP_DB';
  assert.ok(lines.includes('Type=oneshot'));
  assert.ok(lines.includes('User=talaworks-'+mode));
  assert.ok(lines.includes('Group=talaworks-'+mode));
  assert.deepEqual(lines.filter(x=>x.startsWith('LoadCredential=')),['LoadCredential=db-password:/etc/talaworks/credentials/'+mode+'/db-password','LoadCredential=db-ca:/etc/talaworks/credentials/'+mode+'/db-ca']);
  assert.deepEqual(lines.filter(x=>x.startsWith('Environment=')),['Environment='+prefix+'_PASSWORD_FILE=%d/db-password','Environment='+prefix+'_CA_FILE=%d/db-ca']);
  assert.ok(lines.includes('EnvironmentFile=/etc/talaworks/probe-'+mode+'.env'));
  assert.deepEqual(lines.filter(x=>x.startsWith('Exec')),['ExecStart=/usr/bin/node --experimental-strip-types /opt/talaworks-backend/scripts/verify-restricted-tls.ts '+mode+' --confirm']);
  assert.ok(lines.includes('Restart=no'));
  assert.ok(!source.includes('[Install]'));
  assert.ok(!source.includes('TALAWORKS_RESTRICTED_TLS_PROBE_REVIEWED=true'));
  assert.ok(!lines.some(x=>x.startsWith('SetCredential=')));
  for(const setting of ['UMask=0077','NoNewPrivileges=yes','CapabilityBoundingSet=','PrivateTmp=yes','PrivateDevices=yes','ProtectSystem=strict','ProtectHome=yes','RestrictSUIDSGID=yes','ProtectKernelTunables=yes','ProtectKernelModules=yes','ProtectKernelLogs=yes','ProtectControlGroups=yes','LockPersonality=yes','RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6'])assert.ok(lines.includes(setting),setting);
 }
});
