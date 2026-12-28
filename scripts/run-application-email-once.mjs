import {dispatchMail} from '../src/ops/node-mail.mjs';
try{await dispatchMail(process.env)}catch{process.exitCode=1}
