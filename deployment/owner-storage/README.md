# Owner cleanup review

Version 45 retains the managed key release and rebuilds only the subscription handler using the same build command. Apply the owner file cleanup migration before deploying. The owner route passes the signed-in user's session to PostgreSQL. Subscription administration alone grants no owner access.

The review is restricted to managed, single-file, unreleased output drafts from closed cases. The owner must be the author and the recorded uploader. A request checks the selected revision, owner and current file state again, then uses the existing output cleanup request. It does not call Backblaze, grant access to applicant files, release quota or modify retention rules. The list shows at most 100 records.

Keep production cleanup closed until a separate cleanup service can independently verify exact version removal, enforce holds, and release the retained output charge through an audited database finalizer. The current retention trigger prevents release of canonical output charges. Do not enable cleanup by toggling flags alone. Test identity changes, pending requests, unconfirmed provider responses and quota reconciliation before activation.
