// SPDX-License-Identifier: Apache-2.0
// Audits the documents that the Ada service answered for one run with the
// browser's own decoders. Usage: node research-minute-documents.ts FILE
import { readFileSync } from 'node:fs';
import { audit } from './research-minute-controls.ts';

console.log(JSON.stringify(audit(readFileSync(process.argv[2]!, 'utf8'))));
