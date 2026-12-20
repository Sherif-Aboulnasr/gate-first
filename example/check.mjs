import { pathToFileURL } from 'node:url';
const [input, expected] = ['  Blue Sky  ', 'blue-sky'];
const { slug } = await import(pathToFileURL('slug.mjs'));
if (slug(input) !== expected) {
  console.log('FAIL: trim the title and join lowercase words with a dash');
  process.exitCode = 1;
} else console.log('PASS: title becomes blue-sky');
