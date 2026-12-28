// The workspace banner is actor-wide. Never return invitation IDs, role
// grants, buyer records or approval commands to this read-only consumer.
const uuid = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;
const named = value => typeof value === 'string' && value.trim().length > 0;
const validId = value => typeof value === 'string' && uuid.test(value);
const positive = value => Number.isSafeInteger(value) && value > 0;
const statuses = new Set(['waiting', 'approved', 'rejected']);

export function alertSummary(actor, result) {
  const { invitations, notices, roles } = result ?? {};
  if (!Array.isArray(invitations) || !Array.isArray(notices) || !Array.isArray(roles) ||
      notices.length > 20 || !invitations.every(i =>
        validId(i?.id) && validId(i.org) && named(i.name) && positive(i.version) &&
        typeof i.expires === 'string' && Number.isFinite(Date.parse(i.expires)))) {
    throw Error('Incomplete invitation summary');
  }
  const seen = new Set();
  const items = notices.map(item => {
    const { organization, status, count } = item ?? {};
    if (!named(organization) || !statuses.has(status) || !positive(count)) {
      throw Error('Invalid billing notice');
    }
    const key = JSON.stringify([organization, status]);
    if (seen.has(key)) throw Error('Duplicate billing notice');
    seen.add(key);
    return { organization, status, count };
  });
  return { actor, invitationCount:invitations.length, notices:items };
}
