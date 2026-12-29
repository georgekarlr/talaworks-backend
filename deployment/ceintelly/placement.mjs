// Deployment-only helper. Keep this outside the runtime module graph.
export const databaseRegion = 'ap-northeast-1';
const targetRegion = 'aws:' + databaseRegion;

// Cloudflare accepts a region and may return it in normalized target form.
export function nearDatabase(placement) {
  if (!placement || (placement.mode && placement.mode !== 'targeted')) return false;
  const targets = placement.target ?? [placement];
  return Array.isArray(targets) && targets.length === 1 &&
    targets[0]?.region === targetRegion;
}

export function placementUpdate({region, handlers, placement}) {
  if (region !== databaseRegion) throw Error('Verify the current database region.');
  if (!Array.isArray(handlers) || !handlers.includes('fetch')) throw Error('Missing HTTP handler.');
  if (nearDatabase(placement)) return null;
  if (placement && Object.keys(placement).length) throw Error('Review the existing placement first.');
  // PATCH only placement. Never reserialize credentials or other bindings.
  const body = new FormData();
  body.set('settings', JSON.stringify({placement:{region:targetRegion}}));
  return body;
}
