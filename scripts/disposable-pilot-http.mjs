// Only the disposable pilot runner creates this socket and database. No hosted credentials.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { realpathSync, statSync } from 'node:fs'
import { join } from 'node:path'
import pg from 'pg'
import { createApp } from '../src/http/app.ts'

const directory = realpathSync(process.argv[2] ?? '')
assert.match(directory, /^\/tmp\/talaworks-db\.[A-Za-z0-9]{8}$/)
assert.equal(statSync(directory).mode & 0o077, 0)
const db = new pg.Client({
  host: join(directory, 'socket'), port: 55432, user: 'fixture', database: 'pilot_http',
  connectionTimeoutMillis: 5000, statement_timeout: 5000,
})
const issuer = 'https://pilot.invalid'
const origin = 'https://app.invalid'

// Only these fixed names and parameter names can enter the SQL text.
// User values travel as bind parameters. PostgreSQL decides every authorization result.
const signatures = new Map([
  ['tw_c2_session', []],
  ['tw_c3_group_directory_detail', ['p_org', 'p_group']],
  ['tw_c3_group_directory_command', ['p_org', 'p_group', 'p_revision', 'p_command', 'p_target', 'p_preset']],
  ['tw_d1_received', ['p_org']],
  ['tw_d1_staff_detail', ['p_org', 'p_group', 'p_id']],
  ['tw_d1_staff_command', ['p_org', 'p_group', 'p_id', 'p_revision', 'p_command', 'p_reason']],
  ['tw_d1_my_history', ['p_id']],
  ['tw_d1_my_submission', ['p_id']],
])

async function invoke(account, name, params) {
  const keys = signatures.get(name)
  assert.ok(keys, 'Unexpected pilot procedure')
  assert.deepEqual(Object.keys(params).sort(), [...keys].sort())
  const args = keys.map((key, i) => key + ' => $' + (i + 1)).join(', ')
  await db.query('BEGIN')
  try {
    await db.query('SET LOCAL ROLE authenticated')
    const claims = { sub: account.id, session_id: account.session_id }
    await db.query("SELECT set_config('request.jwt.claims',$1,true)", [JSON.stringify(claims)])
    const result = await db.query('SELECT public.' + name + '(' + args + ') AS value', keys.map(k => params[k]))
    await db.query('COMMIT')
    return Response.json(result.rows[0].value)
  } catch (error) {
    await db.query('ROLLBACK')
    if (error.code === '42501' || error.code === '40001') {
      return Response.json({ code: error.code }, { status: error.code === '42501' ? 403 : 409 })
    }
    throw error
  }
}

function simulatedProvider(accounts) {
  const byToken = new Map(accounts.map(a => ['Bearer ' + a.token, a]))
  return async (url, init) => {
    const account = byToken.get(new Headers(init.headers).get('authorization'))
    if (!account) return Response.json({}, { status: 401 })
    const { pathname, origin: host } = new URL(url)
    assert.equal(host, issuer)
    if (pathname === '/auth/v1/user') {
      assert.equal(init.method, 'GET')
      const { id, email, email_confirmed_at } = account
      return Response.json({ id, email, email_confirmed_at, is_anonymous: false })
    }
    assert.equal(init.method, 'POST')
    const match = /^\/rest\/v1\/rpc\/(\w+)$/.exec(pathname)
    assert.ok(match)
    return invoke(account, match[1], JSON.parse(init.body))
  }
}

function client(base) {
  return async (account, path, status = 200, body) => {
    const headers = { origin, 'content-type': 'application/json' }
    if (account) headers.authorization = 'Bearer ' + account.token
    const response = await fetch(base + '/api/v1' + path, {
      method: body ? 'POST' : 'GET', headers, body: JSON.stringify(body),
      redirect: 'error', signal: AbortSignal.timeout(10000),
    })
    assert.equal(response.status, status, 'Unexpected status on ' + path)
    assert.equal(response.headers.get('cache-control'), 'no-store')
    const result = await response.json()
    if (status !== 200) {
      const errors = { 401: 'SIGN_IN_REQUIRED', 403: 'ACCESS_DENIED', 409: 'CONFLICT_REFRESH_AND_RETRY' }
      assert.deepEqual(result, { error: errors[status] })
    }
    return result
  }
}

async function exercise(request, [owner, applicant, outsider, staff], record) {
  const mine = '/data-submissions/' + record.id
  const org = '/organizations/' + record.org_id
  const group = org + '/group-directory/' + record.group_id
  const inbox = org + '/data-received'
  const detail = inbox + '/' + record.group_id + '/' + record.id
  const close = { command: 'close', expectedRevision: record.revision, reason: 'Pilot complete' }

  await request(null, mine, 401)
  for (const account of [owner, applicant, outsider, staff]) {
    const session = await request(account, '/auth/session')
    assert.equal(session.principal.principalId, account.id)
  }
  assert.equal((await request(applicant, mine)).receiptId, record.receipt_id)
  assert.equal((await request(applicant, mine + '/history')).workflow.decision, 'approved')
  await request(outsider, mine, 403)
  await request(outsider, detail, 403)
  await request(owner, mine, 403)
  await request(applicant, detail + '/commands', 403, close)

  async function changeRole(command, preset) {
    const { group: current } = await request(owner, group)
    await request(owner, group + '/commands', 200, {
      command, expectedRevision: current.revision, targetPrincipalId: staff.id, preset,
    })
  }
  await changeRole('assign_role', 'Approver')
  assert.equal((await request(staff, inbox)).items.length, 1)
  assert.deepEqual((await request(staff, detail)).allowedCommands, ['close'])
  await changeRole('revoke_role')
  assert.deepEqual((await request(staff, inbox)).items, [])
  await request(staff, detail, 403)
  await request(staff, detail + '/commands', 403, close)
  await request(owner, detail + '/commands', 409, { ...close, expectedRevision: record.revision - 1 })
  const result = await request(owner, detail + '/commands', 200, close)
  assert.equal(result.workflow.state, 'closed')
  assert.equal((await request(applicant, mine + '/history')).workflow.state, 'closed')
  assert.equal((await request(applicant, mine)).receiptId, record.receipt_id)

  // The simulated identity provider still accepts this token. SQL must reject it.
  const removed = await db.query('DELETE FROM auth.sessions WHERE id=$1 AND user_id=$2', [applicant.session_id, applicant.id])
  assert.equal(removed.rowCount, 1)
  await request(applicant, '/auth/session', 403)
  await request(applicant, mine, 403)
  await request(applicant, mine + '/history', 403)
  assert.equal((await request(owner, detail)).workflow.state, 'closed')
}

await db.connect()
try {
  const guard = await db.query(`SELECT current_user='fixture' AND current_database()='pilot_http'
    AND current_setting('data_directory')=$1 AND current_setting('listen_addresses')=''
    AND inet_server_addr() IS NULL AS ok`, [join(directory, 'data')])
  assert.equal(guard.rows[0].ok, true)
  const users = await db.query(`SELECT u.id,u.email,u.email_confirmed_at,s.id AS session_id
    FROM auth.users u JOIN auth.sessions s ON u.id=s.user_id ORDER BY u.email`)
  const accounts = users.rows.map(row => ({ ...row, token: randomUUID() }))
  assert.deepEqual(accounts.map(a => a.email), [1, 2, 3, 4].map(i => 'pilot' + i + '@example.invalid'))
  const cases = await db.query("SELECT id,org_id,group_id,revision,receipt_id FROM tw_identity.data_submissions WHERE status='submitted'")
  assert.equal(cases.rowCount, 1)
  const app = createApp({
    url: issuer, allowedOrigin: origin, publishableKey: 'sb_publishable_fixture',
    groupDirectoryEnabled: true, groupIntakeSettingsEnabled: true,
    dataIntakeEnabled: true, dataProcessingEnabled: true,
  }, simulatedProvider(accounts))
  app.listen(0, '127.0.0.1')
  await once(app, 'listening')
  try {
    await exercise(client('http://127.0.0.1:' + app.address().port), accounts, cases.rows[0])
    console.log('PASS pilot HTTP and SQL account isolation, permission loss, closure and session revocation')
  } finally {
    await new Promise(resolve => app.close(resolve))
  }
} finally {
  await db.end()
}
