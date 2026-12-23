// Loopback HTTP and synthetic provider adapter shared by the two private rehearsals.
import assert from 'node:assert/strict'
import { once } from 'node:events'
import { createApp } from '../src/http/app.ts'

const issuer = 'https://pilot.invalid'
const origin = 'https://app.invalid'

// Only these fixed names and parameter names can enter the SQL text.
// User values travel as bind parameters. PostgreSQL decides every authorization result.
const signatures = new Map([
  ['tw_c2_session', []],
  ['tw_c3_group_directory_detail', ['p_org', 'p_group']],
  ['tw_c3_group_directory_command', ['p_org', 'p_group', 'p_revision', 'p_command', 'p_target', 'p_preset']],
  ['tw_d1_data_form', ['p_org', 'p_group']],
  ['tw_d1_create_draft', ['p_org', 'p_group', 'p_version', 'p_key']],
  ['tw_d1_draft_command', ['p_id', 'p_revision', 'p_command', 'p_values']],
  ['tw_d1_my_list', []],
  ['tw_d1_received', ['p_org']],
  ['tw_d1_staff_detail', ['p_org', 'p_group', 'p_id']],
  ['tw_d1_staff_command', ['p_org', 'p_group', 'p_id', 'p_revision', 'p_command', 'p_reason']],
  ['tw_d1_my_history', ['p_id']],
  ['tw_d1_my_submission', ['p_id']],
])

async function invoke(db, account, name, params) {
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
    if (error.code === '22023') return Response.json({ code: error.code }, { status: 400 })
    throw error
  }
}

function simulatedProvider(accounts, withSession, failures) {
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
    try {
      return await withSession(db => invoke(db, account, match[1], JSON.parse(init.body)))
    } catch (error) {
      failures.push(error)
      throw error
    }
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
    const allowed = Array.isArray(status) ? status : [status]
    assert.ok(allowed.includes(response.status), 'Unexpected HTTP ' + response.status + ' on ' + path)
    assert.equal(response.headers.get('cache-control'), 'no-store')
    const result = await response.json()
    if (response.status >= 400) {
      const errors = { 400: 'INVALID_REQUEST', 503: 'SERVICE_UNAVAILABLE', 401: 'SIGN_IN_REQUIRED', 403: 'ACCESS_DENIED', 409: 'CONFLICT_REFRESH_AND_RETRY' }
      assert.deepEqual(result, { error: errors[response.status] })
    }
    return result
  }
}

export async function withPilotApp(accounts, withSession, exercise, attachmentPlanningEnabled = false) {
  const failures = []
  const app = createApp({
    url: issuer, allowedOrigin: origin, publishableKey: 'sb_publishable_fixture',
    groupDirectoryEnabled: true, groupIntakeSettingsEnabled: true,
    dataIntakeEnabled: true, dataProcessingEnabled: true, attachmentPlanningEnabled,
  }, simulatedProvider(accounts, withSession, failures))
  app.listen(0, '127.0.0.1')
  await once(app, 'listening')
  try {
    await exercise(client('http://127.0.0.1:' + app.address().port))
  } finally {
    await new Promise(resolve => app.close(resolve))
    if (failures.length) throw failures[0]
  }
}
