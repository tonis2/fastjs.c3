// Packed data-oriented Struct, StructView, and StructArray pools.

function throwsType(fn, expected) {
	try {
		fn();
		return "NO_THROW";
	} catch (e) {
		return e instanceof expected ? e.name : "WRONG:" + e.name + ":" + e.message;
	}
}

// 1. Struct.define metadata, alignment, padding, offsetOf, empty struct.
const S1 = Struct.define("S1", { alive: "bool", x: "f32", flag: "u8" });
const S2 = Struct.define("S2", { a: "u8", b: "i16", c: "f64", d: "u8" });
const Bolt = Struct.define("Bolt", { pos: "vec3", vel: "vec3", hp: "i32", alive: "bool" });
const Mixed = Struct.define("Mixed", { tag: "u8", v2: "vec2", v4: "vec4" });
const Empty = Struct.define("Empty", {});

console.log("meta:", S1.name, S1 instanceof Struct, Object.getPrototypeOf(S1) === Struct.prototype);
console.log("s1-layout:", S1.stride, S1.byteLength, S1.offsetOf("alive"), S1.offsetOf("x"), S1.offsetOf("flag"), S1.offsetOf("missing"));
console.log("s2-layout:", S2.stride, S2.offsetOf("a"), S2.offsetOf("b"), S2.offsetOf("c"), S2.offsetOf("d"));
console.log("bolt-layout:", Bolt.stride, Bolt.offsetOf("pos"), Bolt.offsetOf("vel"), Bolt.offsetOf("hp"), Bolt.offsetOf("alive"));
console.log("mixed-layout:", Mixed.stride, Mixed.offsetOf("tag"), Mixed.offsetOf("v2"), Mixed.offsetOf("v4"));
console.log("empty-layout:", Empty.name, Empty.stride, Empty.byteLength, Empty.offsetOf("anything"));

// 2. All 12 field types: default zero, ranges, wraparound, precision, vectors.
const AllTypes = Struct.define("AllTypes", {
	b: "bool",
	i8: "i8",
	u8: "u8",
	i16: "i16",
	u16: "u16",
	i32: "i32",
	u32: "u32",
	f32: "f32",
	f64: "f64",
	v2: "vec2",
	v3: "vec3",
	v4: "vec4",
});
const z = AllTypes.create();
console.log("zero-defaults:",
	z.b, z.i8, z.u8, z.i16, z.u16, z.i32, z.u32, z.f32, z.f64,
	z.v2, z.v3, z.v4,
	z.byteOffset, z.buffer instanceof ArrayBuffer, z.buffer.byteLength === AllTypes.stride
);

z.b = 1;
z.i8 = -128;
z.u8 = 255;
z.i16 = -32768;
z.u16 = 65535;
z.i32 = -2147483648;
z.u32 = 4294967295;
z.f32 = 16777217; // rounds to 16777216 in binary32
z.f64 = 9007199254740991;
z.v2 = vec2(1.5, -2.25);
z.v3 = vec3(10, 20.5, -30.25);
z.v4 = vec4(0.25, 0.5, 0.75, 1);
console.log("all-max:",
	z.b, z.i8, z.u8, z.i16, z.u16, z.i32, z.u32, z.f32, z.f64,
	z.v2 === vec2(1.5, -2.25),
	z.v3 === vec3(10, 20.5, -30.25),
	z.v4 === vec4(0.25, 0.5, 0.75, 1)
);

// Wraparound, falsy bool, NaN/Inf, exact double PI.
z.b = "";
z.i8 = 128;
z.u8 = -1;
z.i16 = 32768;
z.u16 = -1;
z.i32 = 2147483648;
z.u32 = -1;
z.f32 = NaN;
z.f64 = Math.PI;
console.log("all-wrap:",
	z.b, z.i8, z.u8, z.i16, z.u16, z.i32, z.u32,
	Number.isNaN(z.f32), z.f64 === Math.PI
);

// 3. create(init?), copyFrom, zero, toObject, Object.keys, 'in', hasOwnProperty.
const b1 = Bolt.create({ pos: vec3(1, 2, 3), hp: 75, alive: true });
console.log("create-partial:", b1.pos, b1.vel, b1.hp, b1.alive);
const b2 = Bolt.create(b1);
b2.hp = 99;
console.log("create-clone:", b1.hp, b2.hp, b1.buffer !== b2.buffer);

b2.copyFrom({ vel: vec3(4, 5, 6), hp: 50 });
console.log("copyFrom-obj:", b2.pos, b2.vel, b2.hp, b2.alive);
b1.copyFrom(b2);
console.log("copyFrom-view:", b1.pos, b1.vel, b1.hp, b1.alive);
b1.copyFrom(b1); // self-copy no-op
console.log("copyFrom-self:", b1.pos, b1.hp);

// Cross-type copyFrom copies shared field names with type coercion.
const PartialBolt = Struct.define("PartialBolt", { hp: "f32", pos: "vec3", extra: "i32" });
const pb = PartialBolt.create({ hp: 42.5, pos: vec3(7, 8, 9), extra: 123 });
b1.copyFrom(pb);
console.log("copyFrom-cross:", b1.pos, b1.hp, b1.vel, b1.alive);

const obj = b1.toObject();
b1.zero();
console.log("zero-and-toObject:",
	b1.pos, b1.vel, b1.hp, b1.alive,
	obj.pos, obj.vel, obj.hp, obj.alive,
	Object.keys(b1).join(","),
	"pos" in b1, "nope" in b1, "zero" in b1,
	Object.prototype.hasOwnProperty.call(b1, "pos"),
	Object.prototype.hasOwnProperty.call(b1, "nope")
);

// 4. Contiguous array(N), pool[i], pool[i] = ..., get/set, zero-alloc at(i) & forEach.
const pool = Bolt.array(4);
console.log("pool-meta:",
	pool.length, pool.stride, pool.byteLength, pool.byteOffset,
	pool.buffer instanceof ArrayBuffer, pool.buffer.byteLength === 4 * Bolt.stride
);

// Dedicated views via pool[i]
const v0 = pool[0];
const v1 = pool[1];
v0.pos = vec3(1, 0, 0);
v0.hp = 10;
v0.alive = true;
v1.pos = vec3(2, 0, 0);
v1.hp = 20;
v1.alive = true;
console.log("pool-views:",
	v0 !== v1, v0.buffer === pool.buffer, v0.byteOffset, v1.byteOffset,
	v0.hp, v1.hp, pool[4], pool[-1], 0 in pool, 3 in pool, 4 in pool
);

// Direct assignment pool[i] = obj / view
pool[2] = { pos: vec3(3, 0, 0), vel: vec3(0, 1, 0), hp: 30, alive: true };
pool[3] = v0;
console.log("pool-assign:", pool[2].pos, pool[2].hp, pool[3].pos, pool[3].hp);

// Direct zero-alloc get/set
pool.set(3, "hp", 40).set(3, "pos", vec3(4, 0, 0)).set(3, "alive", false);
console.log("pool-get-set:", pool.get(3, "hp"), pool.get(3, "pos"), pool.get(3, "alive"));

// Pooled cursor via at(i)
const c0 = pool.at(0);
const c1 = pool.at(1);
console.log("cursor-reuse:",
	c0 === c1,
	c0.byteOffset === Bolt.stride,
	c0.hp,
	pool.at(-1), pool.at(4), pool.at(1.5), pool.at(NaN)
);

// Zero-alloc forEach reusing the single cursor + thisArg
const ctx = { scale: 2, sum: 0, sameCursor: true, samePool: true };
pool.forEach(function (item, i, arr) {
	if (item !== c0) this.sameCursor = false;
	if (arr !== pool) this.samePool = false;
	item.hp = item.hp + i;
	item.pos = item.pos + vec3(0, i * this.scale, 0);
	this.sum += item.hp;
}, ctx);
console.log("forEach:", ctx.sameCursor, ctx.samePool, ctx.sum,
	pool.get(0, "hp"), pool.get(1, "hp"), pool.get(2, "hp"), pool.get(3, "hp"),
	pool.get(2, "pos")
);

// 5. Iteration protocol: for-of, spread, destructuring, manual iterator.
const iterHps = [];
for (const item of pool) iterHps.push(item.hp);
const [d0, d1] = pool;
const spread = [...pool];
const it = pool[Symbol.iterator]();
const itFirst = it.next();
it.next(); it.next(); it.next();
const itEnd = it.next();
console.log("iter:",
	iterHps.join(","),
	d0 !== d1, d0.hp, d1.hp,
	spread.length, spread[0] !== spread[3], spread[3].hp,
	itFirst.done, itFirst.value.hp, itEnd.done, itEnd.value
);

// 6. copy, swap (small & large > 256B), zero(i), zero().
pool.copy(0, 2);
pool.copy(1, 1); // self no-op
console.log("copy:", pool.get(0, "hp"), pool.get(0, "pos"), pool.get(1, "hp"));

pool.swap(0, 3);
pool.swap(2, 2); // self no-op
console.log("swap:", pool.get(0, "hp"), pool.get(3, "hp"), pool.get(0, "alive"), pool.get(3, "alive"));

pool.zero(1);
console.log("zero-one:", pool.get(0, "hp"), pool.get(1, "hp"), pool.get(1, "alive"), pool.get(2, "hp"));

pool.zero();
console.log("zero-all:", pool.get(0, "hp"), pool.get(2, "hp"), pool.get(3, "hp"), pool.get(3, "pos"));

// Large struct > 256B stride to test multi-chunk swap.
const bigSchema = {};
for (let k = 0; k < 20; k++) bigSchema["v" + k] = "vec4"; // 20 * 16 = 320 bytes
const Big = Struct.define("Big", bigSchema);
const bigPool = Big.array(2);
bigPool.set(0, "v0", vec4(1, 2, 3, 4)).set(0, "v19", vec4(19, 20, 21, 22));
bigPool.set(1, "v0", vec4(9, 8, 7, 6)).set(1, "v19", vec4(99, 98, 97, 96));
bigPool.swap(0, 1);
console.log("big-swap:", Big.stride, bigPool.get(0, "v0"), bigPool.get(0, "v19"), bigPool.get(1, "v0"), bigPool.get(1, "v19"));

// 7. Zero-copy aliasing: pool.bytes & Type.fromBuffer (aligned & unaligned).
const Packed = Struct.define("Packed", { flag: "u8", val: "u16", x: "f32" });
const pp = Packed.array(2);
pp[0].flag = 0xab;
pp[0].val = 0x1234;
pp[0].x = 1.0; // IEEE754 f32 1.0 = 00 00 80 3f
const bytes = pp.bytes;
console.log("bytes-le:",
	bytes instanceof Uint8Array,
	bytes.buffer === pp.buffer,
	bytes.byteOffset, bytes.length,
	bytes[0], bytes[1], bytes[2], bytes[3],
	bytes[4], bytes[5], bytes[6], bytes[7]
);

// Mutating bytes reflects in struct pool and vice versa.
bytes[8] = 0x7f;
const alias = Packed.fromBuffer(pp.buffer, 8, 1);
alias[0].val = 0x5678;
alias[0].x = -2.5;
console.log("fromBuffer-alias:",
	alias.length, alias.byteOffset, alias.byteLength, alias.buffer === pp.buffer,
	alias.bytes.byteOffset, alias.bytes.length,
	pp[1].flag, pp[1].val, pp[1].x
);

// Full buffer inference & unaligned offset (1-byte header + 2 records = 17 bytes).
const fullView = Packed.fromBuffer(pp.buffer);
console.log("fromBuffer-full:", fullView.length, fullView[0].flag, fullView[1].val);

const unalignedBuf = new ArrayBuffer(1 + 2 * Packed.stride);
const unaligned = Packed.fromBuffer(unalignedBuf, 1, 2);
unaligned[0].flag = 7;
unaligned[0].val = 1000;
unaligned[0].x = 3.25;
unaligned[1].flag = 9;
unaligned[1].val = 2000;
unaligned[1].x = -0.5;
console.log("unaligned:",
	unaligned.byteOffset, unaligned[0].flag, unaligned[0].val, unaligned[0].x,
	unaligned[1].flag, unaligned[1].val, unaligned[1].x
);

// 8. Zero-length pools and tight loop stress.
const emptyPool = Bolt.array(0);
const emptyFromBuf = Bolt.fromBuffer(new ArrayBuffer(0));
let emptyCount = 0;
emptyPool.forEach(() => { emptyCount++; });
emptyPool.zero();
console.log("empty-pool:",
	emptyPool.length, emptyPool.byteLength, emptyPool.bytes.length,
	emptyFromBuf.length, emptyPool.at(0), emptyPool[0],
	emptyCount, [...emptyPool].length
);

const sim = Bolt.array(500);
for (let i = 0; i < sim.length; i++) {
	const item = sim.at(i);
	item.pos = vec3(i, 0, 0);
	item.vel = vec3(1, 2, 3);
	item.hp = i;
	item.alive = (i & 1) === 0;
}
let totalHp = 0;
sim.forEach((item) => {
	item.pos = item.pos + item.vel * 0.5;
	if (item.alive) totalHp += item.hp;
});
console.log("sim-loop:", sim.length, totalHp, sim.get(499, "pos"), sim.get(498, "alive"));

// 8b. Field names shadowing StructView.prototype properties (IC must not confuse them).
const Shadow = Struct.define("Shadow", { buffer: "i32", zero: "f32", byteOffset: "u16" });
const sh = Shadow.create({ buffer: 77, zero: 1.5, byteOffset: 99 });
function readBufferProp(v) { return v.buffer; }
const nonShadow = Bolt.create({ hp: 5 });
console.log("shadow:",
	readBufferProp(nonShadow) instanceof ArrayBuffer,
	readBufferProp(sh),
	sh.zero, sh.byteOffset,
	readBufferProp(nonShadow) instanceof ArrayBuffer
);

// 8c. GC churn: allocate and drop StructTypes, StructArrays, cursors, and standalone views.
let gcCheck = 0;
for (let i = 0; i < 40; i++) {
	const Tmp = Struct.define("Tmp" + i, { a: "i32", p: "vec3" });
	const tp = Tmp.array(8);
	tp.at(3).a = i;
	tp.at(3).p = vec3(i, i + 1, i + 2);
	gcCheck += tp.at(3).a;
}
console.log("gc-churn:", gcCheck, sim.get(10, "hp"), pool.length);

// 9. Error handling.
console.log("err-define:",
	throwsType(() => Struct(), TypeError),
	throwsType(() => new Struct(), TypeError),
	throwsType(() => Struct.define(123, {}), TypeError),
	throwsType(() => Struct.define("Bad", null), TypeError),
	throwsType(() => Struct.define("Bad", { x: "u64" }), TypeError),
	throwsType(() => Struct.define("Bad", { x: 42 }), TypeError),
	throwsType(() => Struct.define("Bad", { 0: "i32" }), TypeError)
);

console.log("err-view:",
	throwsType(() => { z.v2 = vec3(1, 2, 3); }, TypeError),
	throwsType(() => { z.v3 = vec2(1, 2); }, TypeError),
	throwsType(() => { z.v4 = 123; }, TypeError),
	throwsType(() => { z.missing = 1; }, TypeError),
	throwsType(() => { delete z.i32; }, TypeError),
	throwsType(() => z.copyFrom(null), TypeError),
	throwsType(() => Bolt.create(42), TypeError)
);

console.log("err-array:",
	throwsType(() => Bolt.array(-1), RangeError),
	throwsType(() => Bolt.array(1.5), RangeError),
	throwsType(() => Bolt.array(NaN), RangeError),
	throwsType(() => Bolt.fromBuffer({}), TypeError),
	throwsType(() => Packed.fromBuffer(new ArrayBuffer(5)), RangeError),
	throwsType(() => Packed.fromBuffer(new ArrayBuffer(8), 4, 2), RangeError),
	throwsType(() => Packed.fromBuffer(new ArrayBuffer(8), -1), RangeError),
	throwsType(() => pool.get(-1, "hp"), RangeError),
	throwsType(() => pool.get(4, "hp"), RangeError),
	throwsType(() => pool.get(0, "nope"), TypeError),
	throwsType(() => pool.set(0, "nope", 1), TypeError),
	throwsType(() => pool.set(4, "hp", 1), RangeError),
	throwsType(() => pool.copy(0, 4), RangeError),
	throwsType(() => pool.swap(4, 0), RangeError),
	throwsType(() => pool.zero(4), RangeError),
	throwsType(() => { pool[4] = {}; }, RangeError),
	throwsType(() => { pool[0] = 123; }, TypeError),
	throwsType(() => pool.forEach(123), TypeError)
);

console.log("err-this:",
	throwsType(() => Bolt.array.call({}, 1), TypeError),
	throwsType(() => z.zero.call({}), TypeError),
	throwsType(() => pool.swap.call({}, 0, 1), TypeError)
);
