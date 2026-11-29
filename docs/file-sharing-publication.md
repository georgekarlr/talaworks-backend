# Controlled file sharing and public publications — backend plan

Updated: 2026-11-30. Planned, not implemented. Extends [user-linked files API](user-files-api.md) and [submission access](submission-access.md). Applies to case-linked files only, not a personal cloud drive or general public directory.

## 1. Goals and decisions

Allow authorized organizations to show deliberately shared files to other authenticated users or publish selected eligible files on their existing public website, including to visitors who have not signed in. Preserve private applicant ownership and staff authorization. Authentication remains mandatory for every new submission, draft, upload and private case access. Anonymous viewing of an explicitly published file is not guest submission or access to a user's private profile. Approval/release to applicant does not mean publication. Default private and external sharing disabled until group policy and organization authorization explicitly enable it. No automatic public profile for any citizen. No public enumeration by email, name, internal principal ID, case ID, tracking reference, external account ID or other personal identifier.

## 2. Visibility model

| Mode | Eligible audience |
|---|---|
| Private (default) | Verified owner and authorized case processors under existing policy |
| Restricted | Explicit verified recipient principals, with active file-specific grants |
| Organization | Active members of originating organization who also satisfy applicable group/file sharing policy and grant; membership alone not blanket access to group files |
| Shared link | Anyone possessing valid unexpired scoped opaque token, no login if group permits |
| Public | Anyone who knows explicit opaque publication ID or approved public collection ID; anonymous access permitted only to currently published projection |

Visibility adds narrowly authorized read access, never case ownership, processing, replacement, approval, group membership or edit access. Group policy is upper bound; organization sharing disabled or restricted by classification/hold/privacy policy overrides file grants. No public or link access to draft/staged/quarantined/restricted/replaced/removed/disposed bytes, unreleased outputs, internal notes or applicant identity/contact/identity-document files. Default public/link eligibility limited to explicitly released, approved-for-disclosure generic approval outputs. Submitted requirements remain private by default; authenticated restricted sharing only where lawful and explicitly authorized. Do not publish sensitive personal data, identifiers, protected records, signatures, private addresses/contact details or minors' personal records. Where publication is justified, require a separately prepared disclosure-safe file within the same case, not automatic redaction or raw private source. Manual authorized disclosure review, explicit consent or other documented lawful basis where applicable, and audit before publication; owner consent alone cannot override organization policy, third-party privacy, retention or other legal obligations. No blanket compliance claim.

## 3. Sharing and publication authority

Separate group grants manageFileSharing and publishFiles (plus revoke authority) from approve/release/view and organization member management. Owner/payer/admin or external connector key alone does not confer them. Applicant may request sharing or grant permitted access only under originating organization/group policy and explicit file eligibility; no automatic right to publish organization-issued records. Require actual session, group/case/file scope, permitted actor/action, current file state, target audience, purpose, expiry and disclosure approval. Validate old and new scope on updates, deny default. Manage shares via typed commands, no generic visibility PATCH. Owner/processor retains legitimate existing case access independently of sharing grant. Recipient read grants do not expose other cases, staff notes, applicant identity mapping or original files not shared.

For link/public access, generate separate opaque high-entropy identifiers, not internal file IDs. Link tokens cryptographically random, hashed at rest; default expiry required (proposed 7 days, configurable bounded maximum), revoke/rotate anytime, rate limits, no tokens in logs/referrers/analytics. Anyone with a valid link may forward it: disclose before sharing. Public publication optional expiry, explicit revoke/unpublish, no search indexing by default. Public collections (user-facing public profile alias) optional, explicitly created and approved within one organization, opaque publicProfileId unique to that publication context; do not expose canonical principal ID or cross-organization linked identity. No platform-wide directory or unrestricted user-file lookup. A collection contains only explicitly published files included in it, with reviewed display label or public business/entity name where justified; no automatic enumeration of all files for that principal. Do not build public profiles for minors or expose personal identifying data by default. Public listing pagination and filters only within approved projection. Public file can be viewed directly without public profile.

## 4. Proposed API contracts

All paths under /api/v1, final naming subject to API review. Authenticated owner endpoints and external delegated scope remain as defined in user-files-api.md.

| Method and route | Purpose and authorization |
|---|---|
| GET /me/shared-files | Eligible files explicitly shared with verified caller; external session limited to granted org/groups |
| POST /files/:fileId/shares | Authorized create restricted, organization or link grant under policy; publication separately approved |
| GET /files/:fileId/shares | Authorized share management only |
| DELETE /files/:fileId/shares/:shareId | Revoke grant/token, audit; no deletion of source file |
| POST /files/:fileId/publications | Authorized explicit publication after disclosure review; optional approved collection |
| DELETE /files/:fileId/publications/:publicationId | Unpublish/revoke, audit |
| GET /public/files/:publicFileId | Anonymous safe metadata for one active explicit publication |
| GET /public/profiles/:publicProfileId/files | Anonymous bounded list of explicitly included, active publication records for one approved org-scoped collection |
| GET /shared/:shareToken | Safe metadata for a valid unexpired share link |
| POST /public/files/:publicFileId/download-authorization | Recheck active publication and issue scoped transfer |
| POST /shared/:shareToken/download-authorization | Recheck token/policy/expiry and issue scoped transfer |
| POST /me/shared-files/:fileId/download-authorization | Verified recipient authorization and short-lived transfer |

Public routes return only approved descriptive label, published media type/size where safe, publication timestamp, opaque publication ID, approved organization label and optional public-safe collection label. No original filename in normal presentation, private metadata, tracking/case IDs, contacts, storage object keys, internal owner IDs, internal events or permanent origin URLs. Private file list/search/counts remain separate. Invalid/revoked/unpublished/expired IDs neutral unavailable; no existence or count leaks. Public endpoints must not accept arbitrary user ID/email filters or list all public profiles globally. An external website may render an approved public collection or specific publication without exposing application keys or requiring visitor login. For external authenticated private/recipient access maintain delegated user scope; no bypass via public API.

## 5. Data model and architecture

Proposed schema (finalize with selected Supabase inspection and reviewed portable migrations):
- file_visibility_policies: organization/group policy, eligible kinds/classification, allowed modes, expiry and disclosure review rules;
- file_access_grants: group/case/file references, recipient principal or scoped organization audience, mode, grant actor, purpose, expiry/revoked state;
- file_share_links: file/grant scope, hashed token, expiry, revokedAt, creator, safe state;
- file_publications: publicFileId opaque unique, eligible file/group/org reference, disclosure approval/lawful basis reference, approved metadata projection, publication/expiry/revocation state;
- public_profiles (optional org-scoped publication collections): opaque publicProfileId, approved display label, owner reference private; publication membership mapping with same organization constraints; no canonical ID in response;
- file_access_logs/audit: scoped grant, publication, revocation and download authorization events, actor when known, minimal privacy-preserving anonymous access data, retention; never raw token.

Use composite org/group/case/file FK constraints and indexes, immutable case ownership, stable file ID; sharing references existing bytes, no duplicate binary store or file version system. A disclosure-safe separately approved output, if needed, is a distinct case file, not a version. RLS default deny on underlying files, grants, identities and publication tables. Do not grant anon unrestricted reads of underlying tables or direct storage bucket listing. Anonymous API uses narrowly scoped server query/function on active approved publication projection; least privilege, reviewed grants, safe invoker views where appropriate, no generic privileged lookup. Shared resolver evaluates current file state + originating policy + audience/grant/token/publication state before metadata and transfer. File replacement/removal/restriction, group policy tightening, grant expiry and revocation invalidate effective sharing and collection inclusion; new replacement file does not inherit visibility. Public publication must be explicitly renewed after eligible corrective output. Historical retained bytes excluded.

```text
Native / connected site         Anonymous public or link viewer
  verified session/delegation       opaque publication / share token
              |                             |
              +--- scoped file access resolver ---+
                  file state + policy + explicit grant
                  / approved publication + expiry
                             |
             safe metadata projection / authorized transfer
                             |
            existing case-linked file in private storage
            audit / revocation / retention controls
```

## 6. Transfer, revocation and operational safeguards

Private storage stays private; public metadata/link endpoint does not make bucket public. Each view/download rechecks current sharing/publication state. Prefer authorized streaming proxy for anonymous shared/public files if prompt revocation required; short-lived signed GET alternative (proposed 60–300 sec), remaining valid until expiry unless provider supports revocation. Safe content type, Content-Disposition, no active untrusted content inline; disallow download button only UX, cannot prevent copying/screenshot or redistribution of visible bytes. Private/no-store by default; cache only deliberately approved public metadata with bounded TTL and purge/revalidation on unpublish. Do not promise recall of already downloaded or cached public content. TLS, rate limits, bandwidth/abuse controls, safe referrer policy, token redaction, no private logs, CSP/CORS exact origins where appropriate; avoid arbitrary URL fetching, no storage secrets. Public serving costs/egress must be included in $10/TB managed-storage economics; no promise unlimited delivery. Storage outage safe error, no fabricated link. No automatic publication via webhook; signed publication/unpublish event only to authorized subscribers, minimal opaque refs. Support abuse reporting/takedown and disclosure correction workflow, retention-safe revoke independent from deleting files. Audit human approvals, not raw secret tokens; collect minimal access telemetry, retention rules.

Scheduled deletion does not automatically destroy published or shared files. Review/revoke all access, protect active references and holds, revalidate eligibility before irreversible commit; retained cases may show unavailable-file markers but public/shared routes become unavailable. See [retention and capacity](retention-capacity.md).

## 7. Before/after, implementation and tests

Before: only authenticated owner/staff file retrieval. After: existing private retrieval plus distinct restricted grants, scoped links and deliberate public publications. No change to mandatory authentication for submissions, group permissions, case identity, replacement/no versioning, billing, optional storage or native workspace scope.

1. Inspect selected Supabase schema and existing file model; design reviewed portable migration with default private/backfill, no automatic publications or public profiles. Add typed visibility policy, share/publication commands and actor scopes; test pure resolver.
2. Implement authenticated private sharing and recipient list/download, scoped revoke and audit, policy and group grants. Verify RLS with restricted identities.
3. Implement hashed expiring link tokens and explicit approved publication/collection routes; safe metadata projection and per-transfer authorization. Add safe proxy or short-lived adapter, cache/referrer/abuse controls; no direct public bucket.
4. Integrate TalaBridge public site use and minimal signed events; external delegated private access remains org/group scoped. Document API; frontend controls only when separately implemented and user manual updated if behavior changes.
5. Test default private; public/restricted/org/link grants independent; anonymous cannot submit or access private metadata; released approval not automatically public; same email/linked principal across organizations no cross-org leakage; no enumeration by internal ID; unauthorized owner/payer/member/publication actor denied; group policy and classification deny sensitive/unreleased/replaced/draft files; link hash/expiry/revoke, guessed ID, collection membership, stale cache, unpublish, download URL expiry; replacement no inherited grant; output immutable; no raw URL/secret/token logs; staff and recipient scopes; rate limits and storage outage; public egress accounting. Verify no regressions in native /me/files, replacement/repeat, approval/release, quota, migration and retention. Run build/tests and restricted RLS before production.

No production implementation, migrations, provider choice or real files in this documentation change. Publication eligibility defaults, token duration, public collection labeling/indexing and download delivery strategy are proposed safe design decisions to review before implementation.
