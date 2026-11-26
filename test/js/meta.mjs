// import.meta as node has it. Paths differ between machines, so only facts about them print.
import { meta as other, read } from './mod/meta_other.mjs';
console.log(typeof import.meta, Object.getPrototypeOf(import.meta) === null);
console.log(import.meta === import.meta, other !== import.meta, read() === other);
console.log(import.meta.url.startsWith('file:///'), import.meta.url.endsWith('/test/js/meta.mjs'));
console.log(import.meta.url === 'file://' + import.meta.filename);
console.log(import.meta.filename === import.meta.dirname + '/meta.mjs');
console.log(other.dirname === import.meta.dirname + '/mod', other.filename.endsWith('/mod/meta_other.mjs'));
const { dirname, url } = import.meta;
console.log(dirname === import.meta.dirname, typeof url);
console.log(typeof import.meta['filename'], 'url' in import.meta);
import.meta.added = 1;
console.log(import.meta.added, Object.keys(import.meta).includes('added'));
const later = await Promise.resolve().then(() => import.meta);
console.log(later === import.meta);
function inner() { return () => import.meta.dirname; }
console.log(inner()() === dirname);
