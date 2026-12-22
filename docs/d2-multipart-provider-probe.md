# Read-only multipart provider verification

Status: candidate, not run against real storage. No hosting purchase, key issuance or application activation.

## Goal and compatibility decisions
The existing Backblaze Native API v4 contract was reviewed against provider documentation for scoped account authorization, private-bucket lookup, start/finish metadata, part URL and part checksum, generation readback and cancel/delete. The expected start and part URL shapes match the documented API. Provider documentation is not live evidence. Backblaze Native API is IPv4-only according to its API introduction; the chosen host must also support the existing direct Supabase Postgres endpoint (usually IPv6 unless an approved direct IPv4 option exists). Verify both routes from the actual host before issuance. No provider switch, pooler fallback or insecure TLS option.

Before: provider key/bucket checks occurred during runtime preparation or cleanup, requiring other deployment prerequisites. After: a separate operator-only one-destination, one-purpose verification command can perform only account authorization and exact private bucket lookup, without loading DB secrets, opening SQL connections, reading object contents or initiating storage operations. It uses the same scoped access implementation as the runtime, not a divergent key validator. No UI change.

```
Authorized service account -> existing protected role-specific config
 -> exact selected destination -> native v4 authorization
 -> exact account, bucket, prefix and capability check -> private bucket lookup
 -> fixed redacted result (not a live upload or cleanup proof)
```

## Managed bucket check before enrollment

An operator can check the [bucket metadata](https://www.backblaze.com/apidocs/b2-list-buckets) before there is a group, destination or database connection. This optional check only verifies the selected private bucket and effective default encryption for new uploads. It cannot inspect existing objects, prove cleanup, register a destination or enable a file service.

1. Run `node --test tests/managed-bucket-probe.test.ts` locally with synthetic responses. This requires no provider credentials.
2. For live verification, use an approved isolated runner. Independently confirm the target account ID, bucket ID and exact bucket name. Keep all application services and transfer switches off on that runner. Keep TLS verification on.
3. Use a separate [application key](https://www.backblaze.com/apidocs/b2-create-key) limited to this one bucket with exactly `listBuckets` and `readBucketEncryption` and no file prefix. Never add these permissions to a file key. The operator supplies a protected regular file containing one JSON object with five string fields, `accountId`, `bucketId`, `bucketName`, `keyId` and `applicationKey`. Limit the file to 16 KiB and owner access only. Keep credentials out of the repository, arguments, chat, CI and logs.
4. Set `TALAWORKS_MANAGED_BUCKET_PROBE_FILE` to the absolute path of that file. Set `TALAWORKS_MANAGED_BUCKET_PROBE_REVIEWED=true` only for this approved run. Run `npm run --silent verify-managed-bucket -- --check` from the backend checkout. No database, transfer or cleanup credentials are needed.
5. Exit code 0 means the [authorization](https://www.backblaze.com/apidocs/b2-authorize-account) and bucket lookup agreed on the target, the bucket is private, and the provider reported SSE-B2 with AES256. Exit code 64 means invalid arguments. Exit code 1 leaves the result unconfirmed, including when encryption metadata is hidden. Review the protected configuration before another attempt. Record only the reviewed revision, time and redacted outcome. Remove the temporary secret mount after the run.

The next section applies separately to a registered destination. A successful bucket check does not authorize those actions.

## Operator sequence
1. Confirm authorized host and network, reviewed secure credential delivery and correct project/destination; independently check all database gates off. No real keys in Git, CI, chat or command-line arguments. Obtain separate approved transfer and multipart cleanup keys; native cancellation requires writeFiles, so cleanup key remains segregated from API. Existing restricted configuration parser checks file type, size, no-follow and permissions. Operator must verify separate source ownership/physical mounts; string path comparison is not proof of distinct files or keys.
2. Use existing role-specific configuration files only: managed transfer TALAWORKS_ATTACHMENT_DESTINATIONS_FILE (array), BYOS transfer TALAWORKS_BYOS_TRANSFER_FILE (array), managed cleanup TALAWORKS_MULTIPART_MANAGED_CLEANUP_FILE (single object), BYOS cleanup TALAWORKS_MULTIPART_BYOS_CLEANUP_FILE (single object). Set TALAWORKS_MULTIPART_PROVIDER_PROBE_REVIEWED=true for the explicit reviewed probe environment, all enabled flags false. Never disable TLS verification. No DB credentials required.
3. From the matching service account and reviewed checkout, invoke npm run --silent verify-multipart-provider -- <talaworks_managed|byos> <transfer|cleanup> <destination-uuid> --confirm. Destination UUID selects exactly one configuration; no automatic sweep. Keep internal destination IDs out of public logs; process arguments can be visible to authorized host administrators. Fixed output/exit codes 0 verified, 1 unconfirmed, 64 invalid usage. No automatic retries. The check performs only b2_authorize_account and b2_list_buckets; exact account, one bucket, destination prefix, required/no unexpected capabilities per existing adapter, private bucket, verified HTTPS origins. It does not enumerate objects, verify actual DB destination registration, prove read/write/cleanup success or establish recovery readiness.
4. Record redacted success/failure with operator, reviewed version and verification time in private operational evidence. If failure, leave all feature gates disabled and review scoped key/host configuration. Revoke any suspected exposed credentials through the authorized provider account. Actual database/TLS, storage write/readback/cleanup and deployed end-to-end checks remain separate.

Provider references (reviewed 2026-12-04):
- https://www.backblaze.com/apidocs/introduction-to-the-b2-native-api
- https://www.backblaze.com/apidocs/b2-authorize-account
- https://www.backblaze.com/apidocs/b2-list-buckets
- https://www.backblaze.com/apidocs/b2-start-large-file
- https://www.backblaze.com/apidocs/b2-get-upload-part-url
- https://www.backblaze.com/apidocs/b2-finish-large-file
- https://www.backblaze.com/apidocs/b2-download-file-by-id
- https://www.backblaze.com/apidocs/b2-cancel-large-file
- https://www.backblaze.com/docs/cloud-storage-application-key-capabilities

No actual provider call, secret issuance, deployment or gate changes by this implementation.
