# TalaWorks collection integration

Use the existing talaworks-b2-dev Worker. Keep the registered API domain. Package these three modules beside the verified seven stage-activity modules and select worker.mjs as the main module. Preserve all original settings, named exports, secrets and rate limits. Route talaworks.ceintelly.com/ceintelly-qrph to this same Worker. The original API handler receives owner and quote lookups in process.

Bind CEINTELLY_ORDERS to TalaOrders on ceintelly-paymongo-webhook. Use the existing TalaWorks project publishable key. Keep TW_TOKEN in Worker secrets and only its SHA-256 verifier in the local collection schema. This credential authorizes the scoped settlement procedure and never leaves TalaWorks. Retain the schedule `1-59/2 * * * *` for payment delivery. Keep hosted issuance disabled until all account, invoicing and price checks are approved.

The existing activation transaction binds the package to the purchaser and organization before releasing the checkout ticket. Commit a matching receipt and local entitlement before acknowledgement. When draining, keep the binding, credential and schedule active. Preserve manual subscriptions, seat checks and quotas.
