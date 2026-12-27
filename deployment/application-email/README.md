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
