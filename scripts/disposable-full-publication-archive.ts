// Disposable archive pack/replay. Only public evidence; no signer or DB client.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {publicationArchiveBytes,reviewFullPublicationArchive} from '../src/storage/workflow-full-publication-archive-review.ts';
const [mode,...args]=process.argv.slice(2);
const json=(p:string)=>JSON.parse(readFileSync(p,'utf8'));
const decode=(v:string)=>{assert.match(v,/^(?:[a-f0-9]{2})+$/);return Buffer.from(v,'hex').toString('utf8');};
if(mode==='pack'){
 const [revision,material,digest,inventoryPath,...attempts]=args;
 assert.match(revision,/^[12]$/);assert.equal(attempts.length%4,0);
 const payloads=[];
 for(let i=0;i<attempts.length;i+=4)payloads.push({attemptId:attempts[i],proposal:decode(attempts[i+1]),canonicalRecord:decode(attempts[i+2]),evidenceDigest:attempts[i+3]});
 const b=publicationArchiveBytes({snapshot:{bytes:decode(material),digest},inventory:json(inventoryPath),attempts:payloads});
 // CSV COPY, bytea hex input, no large SQL command-line payload.
 console.log(revision+',\\x'+Buffer.from(b,'utf8').toString('hex'));
}else if(mode==='recover'){
 assert.equal(args.length,3);
 const [streamId,issuerId,publicKeySpkiHex,revision,expectedCheckpointDigest,count,headDigest,witnessId,witnessKey,...extra]=args[0].split('|');
 assert.equal(extra.length,0);
 const result=reviewFullPublicationArchive({witnessId,publicKeySpkiHex:witnessKey},{checkpoint:{streamId,issuerId,publicKeySpkiHex,expectedRevision:Number(revision),expectedCheckpointDigest},inventory:{count:Number(count),headDigest}},json(args[1]),json(args[2]));
 console.log([result.revision,result.inventoryCount,result.unresolved,result.freshness,result.execution].join('|'));
}else throw Error('INVALID_PUBLICATION_ARCHIVE_COMMAND');
