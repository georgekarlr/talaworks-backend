// Called by the release packager after bundling the intake entry point.
export function connectRetention(files, retentionSource) {
  const base = files['worker.mjs'];
  const entry = files['intake-entry.mjs'];
  const scheduled = 'scheduled(controller, env) {\n    return checkout.scheduled(controller, scoped(env));';
  if (!base || !entry || base.split(scheduled).length!==2 || files['retention.mjs']) throw Error('Check deployment baseline');
  for (const name of ['managedKey','matchesManagedBucket','documentRemovalStore']) {
    if (!entry.includes('function '+name+'(')) throw Error('Missing document adapter');
  }
  if (!entry.slice(entry.lastIndexOf('export {')).includes('documentRemovalStore')) {
    files['intake-entry.mjs'] = entry + '\nexport {managedKey,matchesManagedBucket,documentRemovalStore};\n';
  }
  files['retention.mjs'] = retentionSource;
  files['worker.mjs'] = "import {runRetention} from './retention.mjs';\nimport * as retentionStorage from './intake-entry.mjs';\n" +
    base.replace(scheduled, `scheduled(controller, env, ctx) {
    ctx.waitUntil(runRetention(env, retentionStorage).catch(() => console.error('Retention check failed')));
    return checkout.scheduled(controller, scoped(env));`);
}
