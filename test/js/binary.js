// Native BinaryWriter and BinaryReader: varints, zigzag, fixed/float, UTF-8, subreader, skip, errors.

function expectThrows(fn, typeName) {
	try {
		fn();
		return "NO_THROW";
	} catch (e) {
		return e.name === typeName && (e instanceof Error);
	}
}

function hex(u8) {
	const out = [];
	for (let i = 0; i < u8.length; i++) {
		out.push(u8[i].toString(16).padStart(2, "0"));
	}
	return out.join(" ");
}

// 1. Basic writer, growth from tiny/zero capacity, chaining, getters, finish & reset reuse.
const w0 = new BinaryWriter(0);
console.log("empty:", w0.length, w0.pos, w0.finish().length);
const chained = w0.u8(0x01).u8(0x7f).u8(0xff).u8(0x100).u8(-1);
console.log("chained:", chained === w0, w0.length, w0.pos, hex(w0.finish()));

const wGrow = new BinaryWriter(2);
for (let i = 0; i < 300; i++) wGrow.u8(i & 0xff);
const grown = wGrow.finish();
console.log("grown:", grown.length, grown[0], grown[127], grown[255], grown[299]);

const snap1 = w0.finish();
w0.reset();
console.log("after reset:", w0.length, w0.pos, snap1.length, hex(snap1));
w0.u8(0xaa).u8(0xbb);
const snap2 = w0.finish();
console.log("reuse independent:", hex(snap1), "|", hex(snap2));

// 2. Varint32, int32, zigzag32, tag.
const wv32 = new BinaryWriter();
wv32.varint32(0)
	.varint32(1)
	.varint32(127)
	.varint32(128)
	.varint32(300)
	.varint32(16384)
	.varint32(0x7fffffff)
	.varint32(0xffffffff)
	.varint32(-1);
const rv32 = new BinaryReader(wv32.finish());
console.log("uint32:",
	rv32.uint32(), rv32.uint32(), rv32.uint32(), rv32.uint32(),
	rv32.uint32(), rv32.uint32(), rv32.uint32(), rv32.uint32(), rv32.int32(),
	"eof:", rv32.eof());

// 10-byte protobuf negative int32 decoded by int32() and uint32().
const wNeg32 = new BinaryWriter();
wNeg32.varint64(-1).varint64(-42).varint64(-2147483648);
const neg32Bytes = wNeg32.finish();
console.log("neg10 len:", neg32Bytes.length);
const rNeg32 = new BinaryReader(neg32Bytes);
console.log("int32 from 10B:", rNeg32.int32(), rNeg32.int32(), rNeg32.int32(), "eof:", rNeg32.eof());
rNeg32.pos = 0;
console.log("uint32 from 10B:", rNeg32.uint32());

const wz32 = new BinaryWriter();
const z32Vals = [0, -1, 1, -2, 2, 127, -128, 100000, -100000, 2147483647, -2147483648];
for (const v of z32Vals) wz32.zigzag32(v);
const rz32 = new BinaryReader(wz32.finish());
const z32Out = [];
for (let i = 0; i < z32Vals.length; i++) z32Out.push(rz32.sint32());
console.log("sint32:", z32Out.join(","), "eof:", rz32.eof());

// 3. Varint64, int64, uint64, zigzag64 (including negative 10-byte & 53-bit timestamps/limits).
const MAX_SAFE = Number.MAX_SAFE_INTEGER; // 9007199254740991
const MIN_SAFE = Number.MIN_SAFE_INTEGER; // -9007199254740991
const TS = 1733525481999;

const wv64 = new BinaryWriter();
wv64.varint64(0)
	.varint64(1)
	.varint64(127)
	.varint64(128)
	.varint64(4294967296)
	.varint64(TS)
	.varint64(MAX_SAFE);
const rv64 = new BinaryReader(wv64.finish());
console.log("uint64:",
	rv64.uint64(), rv64.uint64(), rv64.uint64(), rv64.uint64(),
	rv64.uint64(), rv64.uint64(), rv64.uint64(), "eof:", rv64.eof());

const wi64 = new BinaryWriter();
wi64.varint64(0)
	.varint64(-1)
	.varint64(-2)
	.varint64(-1000000000000)
	.varint64(MIN_SAFE)
	.varint64(MAX_SAFE);
const i64Buf = wi64.finish();
console.log("varint64(-1) bytes:", hex(i64Buf.subarray(1, 11)));
const ri64 = new BinaryReader(i64Buf);
console.log("int64:",
	ri64.int64(), ri64.int64(), ri64.int64(), ri64.int64(),
	ri64.int64(), ri64.int64(), "eof:", ri64.eof());

const wz64 = new BinaryWriter();
const z64Vals = [0, -1, 1, -2, 2, TS, -TS, MAX_SAFE, MIN_SAFE];
for (const v of z64Vals) wz64.zigzag64(v);
const rz64 = new BinaryReader(wz64.finish());
const z64Out = [];
for (let i = 0; i < z64Vals.length; i++) z64Out.push(rz64.sint64());
console.log("sint64:", z64Out.join(","), "eof:", rz64.eof());

// 4. Fixed32, sfixed32, fixed64, sfixed64, float32, float64 (including unaligned & special floats).
const wf = new BinaryWriter();
wf.u8(0x55) // force unaligned offset for every fixed/float write
	.fixed32(0x12345678)
	.fixed32(0xffffffff)
	.sfixed32(-1)
	.sfixed32(-2147483648)
	.fixed64(0)
	.fixed64(TS)
	.fixed64(MAX_SAFE)
	.sfixed64(-1)
	.sfixed64(-TS)
	.sfixed64(MIN_SAFE)
	.float32(1.5)
	.float32(-0.25)
	.float32(Infinity)
	.float32(-Infinity)
	.float32(NaN)
	.float64(Math.PI)
	.float64(-0)
	.float64(1e-300)
	.float64(Infinity)
	.float64(NaN);
const fBytes = wf.finish();
console.log("le32 bytes:", hex(fBytes.subarray(1, 5)));
const rf = new BinaryReader(fBytes);
console.log("u8:", rf.u8());
console.log("fixed32/sfixed32:", rf.fixed32(), rf.fixed32(), rf.sfixed32(), rf.sfixed32());
console.log("fixed64/sfixed64:", rf.fixed64(), rf.fixed64(), rf.fixed64(), rf.sfixed64(), rf.sfixed64(), rf.sfixed64());
const f32a = rf.float32(), f32b = rf.float32(), f32c = rf.float32(), f32d = rf.float32(), f32e = rf.float32();
console.log("float32:", f32a, f32b, f32c, f32d, Number.isNaN(f32e));
const f64a = rf.float64(), f64b = rf.float64(), f64c = rf.float64(), f64d = rf.float64(), f64e = rf.float64();
console.log("float64:", f64a === Math.PI, Object.is(f64b, -0), f64c === 1e-300, f64d === Infinity, Number.isNaN(f64e), "eof:", rf.eof());

// Non-finite and huge floats in 64-bit integer writers must not trigger UB, and crafted NaN tag bits stay canonical NaN.
const wEdge = new BinaryWriter();
wEdge.varint64(NaN).varint64(Infinity).varint64(-Infinity).varint64(1e30).varint64(-1e30).zigzag64(NaN).fixed64(Infinity);
const rEdge = new BinaryReader(wEdge.finish());
console.log("nonfinite64:", rEdge.uint64(), rEdge.uint64(), rEdge.uint64(), rEdge.uint64(), rEdge.uint64(), rEdge.sint64(), rEdge.fixed64(), "eof:", rEdge.eof());
const rForgedNan = new BinaryReader(new Uint8Array([0x34, 0x12, 0x00, 0x00, 0x00, 0x00, 0xfc, 0xff]));
const forgedVal = rForgedNan.float64();
console.log("forged nan safe:", typeof forgedVal === "number" && Number.isNaN(forgedVal));

// 5. Bool (single-byte and multi-byte varint).
const wb = new BinaryWriter();
wb.varint32(0).varint32(1).varint32(300).varint64(MAX_SAFE);
const rb = new BinaryReader(wb.finish());
console.log("bools:", rb.bool(), rb.bool(), rb.bool(), rb.bool(), "eof:", rb.eof());

// 6. Bytes and rawBytes with Uint8Array, subarray, ArrayBuffer, DataView, Int32Array, empty.
const backing = new ArrayBuffer(10);
const fullView = new Uint8Array(backing);
for (let i = 0; i < 10; i++) fullView[i] = 10 + i;
const subView = fullView.subarray(3, 7); // [13, 14, 15, 16]
const dvView = new DataView(backing, 6, 3); // [16, 17, 18]
const i32View = new Int32Array([0x04030201]);

const wBytes = new BinaryWriter();
wBytes.bytes(subView)
	.bytes(new Uint8Array(0))
	.bytes(backing)
	.rawBytes(dvView)
	.rawBytes(i32View);
const bOut = wBytes.finish();
const rBytes = new BinaryReader(bOut);
const b1 = rBytes.bytes();
const b2 = rBytes.bytes();
const b3 = rBytes.bytes();
const b4 = rBytes.rawBytes(3);
const b5 = rBytes.rawBytes(4);
// Mutate b1 to verify it is a copy, not aliasing bOut.
b1[0] = 99;
console.log("bytes:", hex(b1), "|", b2.length, "|", b3.length, b3[0], b3[9], "|", hex(b4), "|", hex(b5), "orig:", bOut[1], "eof:", rBytes.eof());

// 7. UTF-8 strings: empty, ASCII, Latin-1, Cyrillic, CJK, 4-byte emoji surrogate pairs, coercion.
const strs = [
	"",
	"hello world",
	"café résumé",
	"Привет мир",
	"日本語 €100",
	"rocket 🚀 music 𝄞 family 👨‍👩‍👧‍👦",
];
const ws = new BinaryWriter();
for (const s of strs) ws.string(s);
ws.string(12345);
ws.utf8("raw🚀end");
const rs = new BinaryReader(ws.finish());
const decoded = [];
for (let i = 0; i < strs.length; i++) decoded.push(rs.string() === strs[i]);
console.log("strings roundtrip:", decoded.join(","), "coerced:", rs.string(), "raw utf8:", rs.utf8(10), "eof:", rs.eof());

// Static encodeUtf8 / decodeUtf8.
const encEmoji = BinaryWriter.encodeUtf8("Aé€🚀");
console.log("encodeUtf8:", hex(encEmoji), "decodeUtf8:", BinaryReader.decodeUtf8(encEmoji));
console.log("decodeUtf8 slice:", BinaryReader.decodeUtf8(encEmoji, 1, 5), "empty:", BinaryReader.decodeUtf8(new Uint8Array(0)) === "");
console.log("decodeUtf8 ab:", BinaryReader.decodeUtf8(encEmoji.buffer, 6, 4));
console.log("decodeUtf8 dv:", BinaryReader.decodeUtf8(new DataView(encEmoji.buffer, 0, 3)));
console.log("encodeUtf8 empty:", BinaryWriter.encodeUtf8("").length);
// Malformed UTF-8 becomes U+FFFD.
console.log("malformed utf8:", BinaryReader.decodeUtf8(new Uint8Array([0x41, 0xff, 0x42])) === "A\uFFFD" + "B");

// 8. BinaryReader constructor over ArrayBuffer, DataView, TypedArray + offset/length + pos seek.
const rAb = new BinaryReader(backing, 2, 5);
console.log("reader ab:", rAb.length, rAb.pos, rAb.remaining, rAb.u8(), rAb.u8(), rAb.pos, rAb.remaining);
rAb.pos = 0;
console.log("after seek 0:", rAb.u8(), rAb.pos);
rAb.pos = rAb.length;
console.log("at end:", rAb.eof(), rAb.remaining);

const rDv = new BinaryReader(dvView);
console.log("reader dv:", rDv.length, rDv.u8(), rDv.u8(), rDv.u8(), rDv.eof());
const rSub = new BinaryReader(subView, 1, 2);
console.log("reader sub:", rSub.length, rSub.u8(), rSub.u8(), rSub.eof());

// 9. Protobuf-style message with tag, subreader (nested + empty), skip (wire 0, 1, 2, 5).
const inner = new BinaryWriter()
	.tag(1, 0).varint32(42)
	.tag(2, 2).string("nested🚀")
	.finish();

const outer = new BinaryWriter()
	.tag(1, 0).varint64(-999)       // wire 0: skip (10-byte varint)
	.tag(2, 1).fixed64(TS)          // wire 1: skip (8 bytes)
	.tag(3, 2).bytes(inner)         // wire 2: subreader
	.tag(4, 2).bytes(new Uint8Array(0)) // wire 2: empty subreader
	.tag(5, 5).fixed32(0xdeadbeef)  // wire 5: skip (4 bytes)
	.tag(6, 2).string("skip-me")    // wire 2: skip
	.tag(7, 0).varint32(777)        // final known field
	.finish();

const ro = new BinaryReader(outer);
let savedSub = null;
let emptySubEof = false;
let finalVal = 0;
while (!ro.eof()) {
	const t = ro.uint32();
	const field = t >>> 3;
	const wire = t & 7;
	if (field === 3) {
		savedSub = ro.subreader();
	} else if (field === 4) {
		const es = ro.subreader();
		emptySubEof = es.eof() && es.length === 0;
	} else if (field === 7) {
		finalVal = ro.uint32();
	} else {
		ro.skip(wire);
	}
}
console.log("outer done:", ro.eof(), "emptySub:", emptySubEof, "final:", finalVal);

// Verify subreader survived and reads its exact slice.
let subId = 0, subName = "";
while (!savedSub.eof()) {
	const t = savedSub.uint32();
	const field = t >>> 3;
	if (field === 1) subId = savedSub.uint32();
	else if (field === 2) subName = savedSub.string();
	else savedSub.skip(t & 7);
}
console.log("subreader:", subId, subName, "eof:", savedSub.eof());

// Keep a nested subreader alive after dropping its parent reader & Uint8Array, allocate garbage to exercise GC.
function makeOrphanSubreader() {
	const leaf = new BinaryWriter().string("deep-leaf").varint32(7).finish();
	const child = new BinaryWriter().string("alive-after-gc").bytes(leaf).varint32(999).finish();
	const parent = new BinaryWriter().bytes(child).finish();
	return new BinaryReader(parent).subreader();
}
const orphan = makeOrphanSubreader();
for (let i = 0; i < 200; i++) {
	new BinaryWriter(64).string("garbage-" + i).finish();
}
const orphanStr = orphan.string();
const orphanLeaf = orphan.subreader();
const orphanNum = orphan.uint32();
console.log("orphan subreader:", orphanStr, orphanLeaf.string(), orphanLeaf.uint32(), orphanLeaf.eof(), orphanNum, orphan.eof());

// 10. Error handling: constructors, receivers, bounds, truncation, malformed varint, invalid skip wire.
console.log("no new writer:", expectThrows(() => BinaryWriter(), "TypeError"));
console.log("no new reader:", expectThrows(() => BinaryReader(new Uint8Array(1)), "TypeError"));
console.log("bad cap neg:", expectThrows(() => new BinaryWriter(-1), "RangeError"));
console.log("bad cap nan:", expectThrows(() => new BinaryWriter(NaN), "RangeError"));
console.log("bad writer this:", expectThrows(() => BinaryWriter.prototype.u8.call({}, 1), "TypeError"));
console.log("bad reader this:", expectThrows(() => BinaryReader.prototype.u8.call({}, 1), "TypeError"));
console.log("bad reader arg:", expectThrows(() => new BinaryReader("not-bytes"), "TypeError"));
console.log("bad writer bytes:", expectThrows(() => new BinaryWriter().bytes("nope"), "TypeError"));
console.log("bad reader off:", expectThrows(() => new BinaryReader(new Uint8Array(4), 5), "RangeError"));
console.log("bad reader len:", expectThrows(() => new BinaryReader(new Uint8Array(4), 2, 3), "RangeError"));
console.log("bad pos set:",
	expectThrows(() => { const r = new BinaryReader(new Uint8Array(4)); r.pos = -1; }, "RangeError"),
	expectThrows(() => { const r = new BinaryReader(new Uint8Array(4)); r.pos = 5; }, "RangeError"),
	expectThrows(() => { const r = new BinaryReader(new Uint8Array(4)); r.pos = 1.5; }, "RangeError"),
	expectThrows(() => { const r = new BinaryReader(new Uint8Array(4)); r.pos = NaN; }, "RangeError"));

// Truncation errors.
const emptyR = new BinaryReader(new Uint8Array(0));
console.log("trunc empty:",
	expectThrows(() => emptyR.u8(), "RangeError"),
	expectThrows(() => emptyR.uint32(), "RangeError"),
	expectThrows(() => emptyR.uint64(), "RangeError"),
	expectThrows(() => emptyR.fixed32(), "RangeError"),
	expectThrows(() => emptyR.fixed64(), "RangeError"),
	expectThrows(() => emptyR.float32(), "RangeError"),
	expectThrows(() => emptyR.float64(), "RangeError"),
	expectThrows(() => emptyR.bytes(), "RangeError"),
	expectThrows(() => emptyR.string(), "RangeError"),
	expectThrows(() => emptyR.subreader(), "RangeError"));

// Truncated varint & malformed (>10 byte or >64-bit) varint.
const rTruncVarint = new BinaryReader(new Uint8Array([0x80, 0x80]));
console.log("trunc varint:", expectThrows(() => rTruncVarint.uint32(), "RangeError"), "pos preserved:", rTruncVarint.pos);
const rTooLong = new BinaryReader(new Uint8Array([0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01]));
console.log("11B varint:", expectThrows(() => rTooLong.uint64(), "RangeError"), "pos preserved:", rTooLong.pos);
const rOverflow10 = new BinaryReader(new Uint8Array([0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x02]));
console.log("10B overflow:", expectThrows(() => rOverflow10.uint64(), "RangeError"), "pos preserved:", rOverflow10.pos);

// Truncated length-prefixed bytes/string/subreader preserves pos.
const rTruncLen = new BinaryReader(new Uint8Array([5, 1, 2]));
console.log("trunc bytes:", expectThrows(() => rTruncLen.bytes(), "RangeError"), rTruncLen.pos);
console.log("trunc string:", expectThrows(() => rTruncLen.string(), "RangeError"), rTruncLen.pos);
console.log("trunc subreader:", expectThrows(() => rTruncLen.subreader(), "RangeError"), rTruncLen.pos);
console.log("trunc skip LEN:", expectThrows(() => rTruncLen.skip(2), "RangeError"), rTruncLen.pos);

// Invalid wire types and truncated skips.
const rSkip = new BinaryReader(new Uint8Array([1, 2, 3]));
console.log("bad wire:",
	expectThrows(() => rSkip.skip(3), "RangeError"),
	expectThrows(() => rSkip.skip(4), "RangeError"),
	expectThrows(() => rSkip.skip(6), "RangeError"),
	expectThrows(() => rSkip.skip(7), "RangeError"),
	expectThrows(() => rSkip.skip(-1), "RangeError"),
	expectThrows(() => rSkip.skip(NaN), "RangeError"));
console.log("trunc skip fixed:",
	expectThrows(() => rSkip.skip(5), "RangeError"),
	expectThrows(() => rSkip.skip(1), "RangeError"));
console.log("rawBytes/utf8 oob:",
	expectThrows(() => rSkip.rawBytes(4), "RangeError"),
	expectThrows(() => rSkip.rawBytes(-1), "RangeError"),
	expectThrows(() => rSkip.utf8(4), "RangeError"),
	expectThrows(() => rSkip.utf8(NaN), "RangeError"));
