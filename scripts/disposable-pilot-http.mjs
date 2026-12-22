// Only the disposable pilot runner creates this socket and database. No hosted credentials.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { realpathSync, statSync } from 'node:fs'
import { join } from 'node:path'
import pg from 'pg'
import { withPilotApp } from './pilot-http-fixture.mjs'

const directory = realpathSync(process.argv[2] ?? '')
assert.match(directory, /^\/tmp\/talaworks-db\.[A-Za-z0-9]{8}$/)
assert.equal(statSync(directory).mode & 0o077, 0)
const db = new pg.Client({
  host: join(directory, 'socket'), port: 55432, user: 'fixture', database: 'pilot_http',
  connectionTimeoutMillis: 5000, statement_timeout: 5000,
})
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
  await withPilotApp(accounts, run => run(db), request => exercise(request, accounts, cases.rows[0]))
  console.log('PASS pilot HTTP and SQL account isolation, permission loss, closure and session revocation')
} finally {
  await db.end()
}
