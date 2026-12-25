#!/bin/sh
# Copies the legal texts out of the shared package, which stays their only source.
set -e
cd "$(dirname "$0")/.."
SHARED="${1:-../music-collector-shared}"
bun -e "
const { LEGAL_DOCUMENTS } = await import('$(cd "$SHARED" && pwd)/src/legal/documents.ts');
await Bun.write('Rekordo/Resources/legal.json', JSON.stringify(LEGAL_DOCUMENTS, null, 1) + '\n');
console.log(LEGAL_DOCUMENTS.map((d) => d.id + ' ' + d.version).join(', '));
"
