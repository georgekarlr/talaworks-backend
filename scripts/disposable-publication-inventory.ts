import {readFileSync} from 'node:fs';
import {derivePublicationInventory,reviewPublicationInventory} from '../src/storage/workflow-publication-inventory-review.ts';
const [streamId,expectedPath,readbackPath]=process.argv.slice(2);
const expected=derivePublicationInventory(streamId,JSON.parse(readFileSync(expectedPath,'utf8')));
const actual=JSON.parse(readFileSync(readbackPath,'utf8'));
const reviewed=reviewPublicationInventory(streamId,{count:expected.count,headDigest:expected.headDigest},actual.events,actual.attempts,actual.records);
console.log([reviewed.count,reviewed.committedRevision,reviewed.unresolved.length].join('|'));
