// Object identity across a value and a field: the checks that broke when
// Android's tagged heap pointers came back from a value without their tag.

console.log([] instanceof Array, {} instanceof Object, new Map() instanceof Map);
class Base {}
class Derived extends Base {}
const d = new Derived();
console.log(d instanceof Derived, d instanceof Base, Base.prototype.isPrototypeOf(d));
console.log(Object.getPrototypeOf(d) === Derived.prototype, Array.isArray([]));
console.log(Promise.resolve(1) instanceof Promise, new Error('x') instanceof Error);

// Strings grown in place, then shared and grown again.
let s = 'a';
for (let i = 0; i < 200; i++) s += String.fromCharCode(97 + (i % 26));
const t = s;
s += '!';
console.log(s.length, t.length, s.slice(-3), t.slice(-2), s.startsWith(t));

// Cycles are found by identity.
const loop = { name: 'loop' };
loop.self = loop;
try {
	JSON.stringify(loop);
} catch (e) {
	console.log(e instanceof TypeError);
}
