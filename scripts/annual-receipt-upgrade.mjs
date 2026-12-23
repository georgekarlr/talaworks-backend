// Emit a single atomic upgrade for the existing closed deployment.
// No connection, secrets, DML, grants or checkout activation.
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {pathToFileURL} from 'node:url';

const targets=[
  {
    name:'tw_identity.annual_payment_status_v1(uuid)',file:'pending-annual-plan',tag:'$function$',
    sourceHash:'5d36d9178d5324c5c2b585563d43a173ce3c575d0273e496cf96354ac77a32d3',
    previous:'ff2ad078560b1edf3c38738e200685afc18ecaa9fda550e13e781f909ef1cd6a',
    reviewed:'44edd195c09c2a6853db607ffe9cf908175731d6d58e67a424fc09ab4a6879fc',
    roles:['authenticated','postgres'],
  },
  {
    name:'tw_annual_monitoring.owner_command_v1(text,text)',file:'annual-owner-command',tag:'$command$',
    sourceHash:'875af6fc08747d9f554e6a3477874159b298ee4f51148c60b21ce9c363f79069',
    previous:'7b5190a237e0bacc2314840c57738285cd465435050f6a7a68de8df28caf70c4',
    reviewed:'02511049b42a136e1ce7d76cee97876725847cda20d6c50680b5f5e89454aeca',
    roles:['postgres'],
  },
];

function definition({file,tag,sourceHash}){
  const source=readFileSync(new URL('../docs/sql/'+file+'.sql',import.meta.url),'utf8');
  if(createHash('sha256').update(source).digest('hex')!==sourceHash)throw Error('Unexpected annual SQL source');
  const [head,body,tail,...rest]=source.split(tag);
  if(!tail?.startsWith(';')||rest.length||!body)throw Error('Unexpected annual function source');
  const start=head.indexOf('CREATE ');
  if(start<0||head.slice(start).includes(';'))throw Error('Unexpected annual function header');
  return head.slice(start).replace(/^CREATE FUNCTION /,'CREATE OR REPLACE FUNCTION ')+tag+body+tag+';';
}

function upgrade({name,previous,reviewed,roles,...source}){
  const change=definition(source);
  return `
  target := '${name}'::regprocedure;
  SELECT proacl, encode(sha256(convert_to(prosrc,'UTF8')),'hex') INTO STRICT original_acl, version
  FROM pg_proc WHERE oid=target AND proowner='postgres'::regrole AND prosecdef
    AND prorettype='jsonb'::regtype AND proconfig @> ARRAY['search_path=""'];
  IF (SELECT array_agg(pg_get_userbyid(grantee)::text ORDER BY pg_get_userbyid(grantee)::text)
      FROM aclexplode(original_acl) WHERE privilege_type='EXECUTE')
      IS DISTINCT FROM '{${roles.join(',')}}'::text[] THEN
    RAISE EXCEPTION 'Unexpected annual permissions for %',target;
  END IF;
  IF version='${previous}' THEN
${change}
  ELSIF version IS DISTINCT FROM '${reviewed}' THEN
    RAISE EXCEPTION 'Unreviewed annual definition for %',target;
  END IF;
  IF NOT EXISTS(SELECT FROM pg_proc WHERE oid=target AND proacl=original_acl
      AND proowner='postgres'::regrole AND prosecdef
      AND encode(sha256(convert_to(prosrc,'UTF8')),'hex')='${reviewed}') THEN
    RAISE EXCEPTION 'Annual upgrade verification failed for %',target;
  END IF;`;
}

export function receiptUpgrade(){
  return `DO $receipt_upgrade$
DECLARE target regprocedure; original_acl aclitem[]; version text;
BEGIN
  SET LOCAL lock_timeout='3s';
  IF current_user<>'postgres' OR session_user<>'postgres' THEN
    RAISE EXCEPTION 'Database owner required';
  END IF;
  IF EXISTS(SELECT FROM tw_billing_private.annual_checkout_claims_v1 WHERE NOT settled)
    OR EXISTS(SELECT FROM tw_annual_monitoring.evidence_v1) THEN
    RAISE EXCEPTION 'Annual payment work is pending';
  END IF;
${targets.map(upgrade).join('\n')}
END
$receipt_upgrade$;`;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href)console.log(receiptUpgrade());
