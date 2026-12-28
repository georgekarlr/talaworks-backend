-- One read-only snapshot for an authorized operations connection. No individual identifiers.
WITH signals(code,active) AS (VALUES
 ('mail_verification',NOT EXISTS (SELECT FROM tw_identity.notice_email_start_v1
    WHERE singleton AND last_failure IS NULL AND verified_at>now()-interval '25 hours'
    AND check_after>now()-interval '15 minutes')),
 ('mail_delayed',EXISTS (SELECT FROM tw_identity.notice_email_jobs_v1
    WHERE (state='pending' AND next_at<now()-interval '15 minutes')
       OR (state='sending' AND next_at<now()-interval '10 minutes'))),
 ('mail_delivery_review',EXISTS (SELECT FROM tw_identity.notice_email_jobs_v1
    WHERE state IN ('uncertain','failed') AND next_at>now()-interval '24 hours')),
 ('storage_recovery',EXISTS (SELECT FROM tw_identity.storage_attempts_v2
    WHERE cleaned_at IS NULL AND (recovery_frozen_at IS NOT NULL OR
      (published_at IS NULL AND expires_at<now()-interval '15 minutes')))),
 ('owner_pending',EXISTS (SELECT FROM tw_attachment_http_private.owner_files_v1
    WHERE state='pending' AND created_at<now()-interval '15 minutes')),
 ('owner_deletion_review',EXISTS (SELECT FROM tw_attachment_http_private.owner_files_v1
    WHERE state='deleting'))
)
SELECT coalesce(jsonb_agg(code ORDER BY code) FILTER (WHERE active),'[]'::jsonb) AS alerts
FROM signals;
