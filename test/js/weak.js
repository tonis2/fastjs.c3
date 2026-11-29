// WeakMap and WeakSet: keys, methods, errors, subclassing, inspection, ephemeron chains.
const a = { id: 1 };
const b = [2];
const c = function f() {};
const s = Symbol('k');
const p = new Proxy({}, {});

const wm = new WeakMap([[a, 'a'], [b, undefined]]);
console.log(wm instanceof WeakMap, Object.prototype.toString.call(wm), wm);
console.log(wm.has(a), wm.get(a), wm.has(b), wm.get(b), wm.has(c), wm.get(c));
console.log(wm.set(c, 3).set(s, 'sym').set(p, 'proxy').set(wm, 'self') === wm);
console.log(wm.get(c), wm.get(s), wm.get(p), wm.get(wm));
console.log(wm.set(a, 'a2').get(a));
console.log(wm.delete(b), wm.delete(b), wm.has(b));

// Invalid keys: get/has/delete return undefined/false without throwing; set throws TypeError.
for (const bad of [null, undefined, 0, NaN, 'str', true, false]) {
	console.log(wm.get(bad), wm.has(bad), wm.delete(bad));
}
let setErrors = 0;
for (const bad of [null, undefined, 1, 'x', true]) {
	try { wm.set(bad, 1); } catch (e) { if (e instanceof TypeError) setErrors++; }
}
console.log('setErrors', setErrors);

// WeakSet
const ws = new WeakSet([a, b, a]);
console.log(ws instanceof WeakSet, Object.prototype.toString.call(ws), ws);
console.log(ws.has(a), ws.has(b), ws.has(c));
console.log(ws.add(c).add(s).add(p) === ws);
console.log(ws.has(c), ws.has(s), ws.has(p));
console.log(ws.delete(a), ws.delete(a), ws.has(a));
for (const bad of [null, undefined, 0, 'str', false]) {
	console.log(ws.has(bad), ws.delete(bad));
}
let addErrors = 0;
for (const bad of [null, undefined, 1, 'x', false]) {
	try { ws.add(bad); } catch (e) { if (e instanceof TypeError) addErrors++; }
}
console.log('addErrors', addErrors);

// Nullish constructor arguments and constructor/receiver checks.
console.log(new WeakMap(null).has(a), new WeakMap(undefined).has(a));
console.log(new WeakSet(null).has(a), new WeakSet(undefined).has(a));
const checks = [
	() => WeakMap(),
	() => WeakSet(),
	() => new WeakMap([[1, 'bad']]),
	() => new WeakMap(['not-an-object']),
	() => new WeakSet([42]),
	() => WeakMap.prototype.get.call({}, a),
	() => WeakMap.prototype.has.call(ws, a),
	() => WeakSet.prototype.has.call(wm, a),
	() => Map.prototype.has.call(wm, a),
];
console.log('typeErrors', checks.filter(fn => {
	try { fn(); return false; } catch (e) { return e instanceof TypeError; }
}).length);

// Subclassing.
class SubWM extends WeakMap {
	constructor(entries, tag) { super(entries); this.tag = tag; }
}
class SubWS extends WeakSet {
	constructor(items, tag) { super(items); this.tag = tag; }
}
const swm = new SubWM([[a, 99]], 'm');
const sws = new SubWS([a], 's');
console.log(swm instanceof SubWM, swm instanceof WeakMap, swm.tag, swm.get(a));
console.log(sws instanceof SubWS, sws instanceof WeakSet, sws.tag, sws.has(a));

// Chained ephemerons surviving allocation churn.
const root = { r: 1 };
const m1 = new WeakMap();
const m2 = new WeakMap();
{
	const mid = { m: 2 };
	m1.set(root, mid);
	m2.set(mid, { leaf: 'ok' });
}
for (let i = 0; i < 500; i++) {
	const tmp = { i };
	m1.set(tmp, { back: tmp, data: [i, i + 1] });
}
console.log(m2.get(m1.get(root)).leaf);
