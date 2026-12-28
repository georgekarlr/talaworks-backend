# Application email

After the Action Center migration apply application-email.sql, application-email-health.sql
and application-email-verification.sql in that order. The last migration scopes status
updates to the configuration row for PostgREST deployments with safe updates enabled.
Bundle the stage activity entry as before and bundle this directory’s mail module
as ESM with node:crypto external. In the production entry add the imports

```js
import {connect} from 'cloudflare:sockets';
import {runMail} from './mail.mjs';
```

Inside the existing scheduled handler, alongside retention and billing, call

```js
ctx.waitUntil(runMail(env,connect).catch(()=>console.error('Mail delivery unavailable')));
```

Use the existing two-minute schedule and Node compatibility. Set SMTP_HOST,
SMTP_PORT (587 for STARTTLS or 465 for implicit TLS) and SMTP_FROM (bare approved
address). Store SMTP_USER and SMTP_PASSWORD as Worker secrets. Never include
them in a build, repository or log. Keep the existing database proof key and
public API configuration. No HTTP request can invoke the scheduler.

The first configured tick authenticates without sending a message. A failed
initial check pauses delivery until verification succeeds. Verification repeats
daily. The inbox checks both sender configuration and recent authentication.
Provider acceptance does not guarantee inbox delivery.

Only events from the previous 24 hours after activation and per-topic consent
are eligible. Each tick scans up to 25 accounts in rotation and sends up to
eight notices. The signed claim rechecks consent, account and stage visibility.
No recipients, subjects or message bodies are persisted in the queue. Temporary
failures use up to five attempts. Lost confirmations after DATA are uncertain
and require operator review to avoid duplicate sends. Delivery IDs and outcomes
expire after 30 days. Monitor aggregate states without logging personal data.

```sql
select verified_at,check_after,last_failure from tw_identity.notice_email_start_v1;
select state,count(*) from tw_identity.notice_email_jobs_v1 group by state;
```

Removing the notification SMTP password pauses delivery independently of Auth.

## Standalone scheduled sender

The existing production schedule remains in place. Never run both schedulers against the same queue. For a future Node deployment, use the same protected sender configuration, publishable API key, Supabase URL, server proof and exact HTTPS frontend origin. The process uses the existing signed queue and does not need a Cloudflare binding. It supports implicit TLS on 465 and mandatory STARTTLS on 587. Keep the system certificate store current.

After retiring the old schedule in a planned handover, set `TALAWORKS_MAIL_DISPATCH_ENABLED=true` and `TALAWORKS_MAIL_DISPATCH_REVIEWED=true` only on the dedicated sender. Run `node scripts/run-application-email-once.mjs` as a non-overlapping two-minute job. This is a real delivery command. An initial verification may be followed by actual queued messages in the same invocation. For isolated tests use `node --test tests/application-email.test.mjs tests/node-mail.test.mjs` with OpenSSL available for the temporary local certificate.

Enable `TALAWORKS_MAIL_DELIVERY_CONFIGURED=true` on the Node API only once the sender operates independently. The Action Center also requires writes enabled and a current database verification. No SMTP password is needed on the interactive API. Disable the display switch and scheduled process together to pause. Route nonzero exits, absent scheduled runs and the aggregate `dispatch_failure` signal to the operator. Preserve uncertain deliveries for review. Do not replay an entire batch.
