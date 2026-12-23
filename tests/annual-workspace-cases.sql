-- Read-only cases with synthetic organizations, staff and invoices.
-- The four SELECT bodies are taken from the migration. Only relation and parameter names are mapped to CTEs.
WITH cases(id,priority,expiration,revoked,amount,months,seat_count,tb,gb,expected) AS (
 VALUES
 (1,'{}'::integer[],false,false,100,12,1,0,0,ARRAY[10,11]),
 (2,ARRAY[12],false,false,100,12,1,0,0,ARRAY[10,12]),
 (3,'{}',false,true,100,12,1,1,5,ARRAY[10,12]),
 (4,ARRAY[12],true,false,100,12,1,0,0,'{}'),
 (5,'{}',false,false,99,12,1,0,0,'{}'),
 (6,'{}',false,false,100,1,1,0,0,'{}'),
 (7,'{}',false,false,100,12,0,0,0,ARRAY[10]),
 (8,'{}',false,false,100,12,2,0,0,ARRAY[10,11,12])
), organizations AS (SELECT id,10 owner_id,'active' status FROM cases),
memberships AS (
 SELECT c.id org_id,n principal_id,n id,n joined_at,
  CASE WHEN n=11 AND c.revoked THEN 'revoked' ELSE 'active' END status
 FROM cases c CROSS JOIN generate_series(10,12) n
), seat_preferences_v1 AS (SELECT id org_id,priority FROM cases),
organization_entitlement AS (SELECT id org_id,id invoice_id FROM cases),
organization_invoices AS (
 SELECT id invoice_id,id org_id,months interval_months,1+seat_count billable_members,
  tb managed_storage_tb,gb additional_database_gb,100 payable_minor,'TEST' payable_currency,id merchant_reference,
  statement_timestamp()-interval '1 day' period_start,
  statement_timestamp()+CASE WHEN expiration THEN interval '0 days' ELSE interval '1 day' END period_end
 FROM cases
), organization_payment_receipts AS (
 SELECT id invoice_id,amount paid_minor,'TEST' currency,id merchant_reference,id provider_checkout_id FROM cases
), organization_checkout_binding AS (
 SELECT id invoice_id,id merchant_reference,id checkout_id FROM cases
), results AS (
 SELECT c.id,c.expected,info.actual,info.owner_renewal,info.staff_renewal,info.file_size,info.db_size,c.tb,c.gb
 FROM cases c CROSS JOIN LATERAL (
 WITH annual_terms(ends_at,staff_seats,file_bytes,database_bytes) AS (
 SELECT i.period_end,i.billable_members-1,
   1000000000::bigint+i.managed_storage_tb::bigint*1000000000000,
   (1::bigint+i.additional_database_gb)*1000000000
 FROM organization_entitlement e
 JOIN organization_invoices i ON i.org_id=e.org_id AND i.invoice_id=e.invoice_id
 JOIN organization_payment_receipts r ON r.invoice_id=i.invoice_id
 JOIN organization_checkout_binding cb ON cb.invoice_id=i.invoice_id
  AND cb.merchant_reference=i.merchant_reference AND cb.checkout_id=r.provider_checkout_id
 WHERE e.org_id=c.id AND i.interval_months=12
  AND i.period_start<=statement_timestamp() AND statement_timestamp()<i.period_end
  AND i.payable_currency=r.currency AND i.payable_minor=r.paid_minor AND i.merchant_reference=r.merchant_reference
),
 ranked_staff(principal,position_no) AS (
 SELECT m.principal_id,row_number() over(order by array_position(s.priority,m.principal_id) nulls last,m.joined_at,m.id)
 FROM memberships m JOIN organizations o ON o.id=m.org_id
 LEFT JOIN seat_preferences_v1 s ON s.org_id=o.id
 WHERE m.org_id=c.id AND m.status='active' AND m.principal_id<>o.owner_id AND o.status='active'
)
 SELECT ARRAY(SELECT v FROM generate_series(10,12) v WHERE (
 SELECT CASE WHEN a.ends_at IS NULL THEN
  CASE WHEN EXISTS (SELECT 1 FROM organization_payment_receipts r JOIN organization_invoices i USING(invoice_id)
   WHERE i.org_id=o.id AND i.period_end<=statement_timestamp()) THEN 'expired' ELSE 'unsubscribed' END
 WHEN o.owner_id=v OR EXISTS (SELECT 1 FROM ranked_staff s WHERE s.principal=v AND s.position_no<=a.staff_seats)
 THEN 'active' ELSE 'seat_required' END
 FROM organizations o JOIN memberships m ON m.org_id=o.id
 LEFT JOIN annual_terms a ON true
 WHERE o.id=c.id AND o.status='active' AND m.status='active' AND m.principal_id=v
)='active' ORDER BY v) actual,
 (
 SELECT EXISTS(SELECT 1 FROM organizations o JOIN memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id
 WHERE o.id=c.id AND o.status='active' AND o.owner_id=10 AND m.status='active' AND EXISTS(SELECT 1 FROM annual_terms))
) owner_renewal,
 (
 SELECT EXISTS(SELECT 1 FROM organizations o JOIN memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id
 WHERE o.id=c.id AND o.status='active' AND o.owner_id=12 AND m.status='active' AND EXISTS(SELECT 1 FROM annual_terms))
) staff_renewal,
 (SELECT file_bytes FROM annual_terms) file_size,(SELECT database_bytes FROM annual_terms) db_size
 ) info
)
SELECT id,actual=expected AND owner_renewal=(cardinality(expected)>0) AND NOT staff_renewal
 AND CASE WHEN cardinality(expected)=0 THEN file_size IS NULL AND db_size IS NULL
 ELSE file_size=1000000000::bigint+tb*1000000000000::bigint AND db_size=(1+gb)*1000000000::bigint END AS passed
FROM results ORDER BY id;
