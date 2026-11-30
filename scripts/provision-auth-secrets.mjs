// Run on the authorized backend host, not in a frontend build or CI logs.
// Creates a restricted, new file; refuses to overwrite existing credentials.
import { generateKeyPairSync, randomBytes, createHash } from 'node:crypto';
import { openSync, closeSync, writeFileSync } from 'node:fs';
const path = process.argv[2];
if (!path) throw new Error('Provide an absolute path outside the repository in a protected directory.');
if (!path.startsWith('/')) throw new Error('Use an absolute protected path.');
const {privateKey} = generateKeyPairSync('rsa', {modulusLength:3072});
const pem = privateKey.export({type:'pkcs8',format:'pem'}).toString();
const secret = randomBytes(32).toString('hex');
const kid = randomBytes(16).toString('hex');
const fd = openSync(path,'wx',0o600);
try {
  writeFileSync(fd, 'TALAWORKS_AUTH_PRIVATE_KEY_PEM="'+pem.trim()+'"\nTALAWORKS_AUTH_KEY_ID='+kid+'\nTALAWORKS_AUTH_CHALLENGE_SECRET='+secret+'\n');
} finally { closeSync(fd); }
// Only the digest (not the shared secret or key) is needed for DB provisioning.
const hash = createHash('sha256').update(secret,'utf8').digest('hex');
console.log('Protected environment file created. Provision challenge_config using this SHA-256 digest:');
console.log(hash);
