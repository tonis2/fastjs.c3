// First-class immutable vec2, vec3, vec4 values.

function throwsType(fn, expected) {
	try {
		fn();
		return "NO_THROW";
	} catch (e) {
		return e instanceof expected ? e.name : "WRONG:" + e.name;
	}
}

// 1. Construction (0 args, splat, vec convert, mixed flattening, with/without new).
console.log("ctor-zero:", vec2(), vec3(), vec4());
console.log("ctor-splat:", vec2(5), vec3(1.5), vec4(-2));
const v2 = vec2(1, 2);
const v3 = vec3(1, 2, 3);
const v4 = vec4(1, 2, 3, 4);
console.log("ctor-exact:", v2, v3, v4);
console.log("ctor-convert:", vec2(v3), vec3(v2), vec4(v2), vec3(v4));
console.log("ctor-flat:", vec3(v2, 5), vec3(1, vec2(2, 3)), vec4(v3, 9), vec4(v2, vec2(7, 8)), vec4(1, vec2(2, 3), 4));
console.log("ctor-new:", new vec2(3, 4), new vec3(1, 2, 3), new vec4(2));
console.log("ctor-errs:",
	throwsType(() => vec3(1, 2), TypeError),
	throwsType(() => vec2(1, 2, 3), TypeError),
	throwsType(() => vec3(v2, v2), TypeError),
	throwsType(() => vec4(v2, 3), TypeError),
	throwsType(() => Vec(), TypeError),
	throwsType(() => new Vec(), TypeError)
);

// 2. Formatting, toString, inspect, template literals.
console.log("fmt:", vec2(1, 2.5), vec2(0.1, 0.2), vec2(-0, 0), vec3(10, -3.75, 0.5).toString());
console.log("tpl:", `p=${v3}`);
console.log("nested:", [v2, v3], { pos: v3 });

// 3. Arithmetic operators and unary negation.
console.log("add:", v2 + vec2(10, 20), v2 + 5, 5 + v2);
console.log("sub:", vec3(10, 20, 30) - v3, v3 - 1, 10 - v3);
console.log("mul:", v3 * vec3(2, 3, 4), v3 * 2, 2 * v3);
console.log("div:", vec2(10, 20) / vec2(2, 4), vec2(10, 20) / 2, 1 / vec2(2, 4));
console.log("mod:", vec2(7, 10) % vec2(4, 3), vec2(7, 10) % 4, 10 % vec2(3, 4));
console.log("neg:", -v3, -vec2(0, 5) === vec2(0, -5));
console.log("concat:", "p=" + v3, v2 + "!", "" + v2, v2 + { toString() { return "!"; } }, v2 + { valueOf() { return 10; } });
let acc = vec2(1, 2);
const orig = acc;
acc += vec2(3, 4);
acc *= 2;
console.log("compound:", orig, acc);
console.log("truthy:", Boolean(vec2(0, 0)), !vec2(0, 0));

// 4. Value equality (===, !==, ==, !=, NaN, -0).
const nv = vec2(NaN, 1);
console.log("eq:",
	vec2(1, 2) === vec2(1, 2),
	vec2(1, 2) !== vec2(1, 3),
	vec2(1, 2) === vec3(1, 2, 0),
	vec2(1, 2) == vec2(1, 2),
	vec2(1, 2) == vec3(1, 2, 0),
	vec2(1, 2) == "vec2(1, 2)",
	vec2(1, 2) == null,
	vec2(-0, 0) === vec2(0, 0),
	nv === nv,
	nv === vec2(NaN, 1),
	nv !== nv
);

// 5. Swizzles (xyzw & rgba, out-of-range, mixed sets).
console.log("swiz-1:", v4.x, v4.y, v4.z, v4.w, v4.r, v4.g, v4.b, v4.a);
console.log("swiz-n:", v3.xz, v3.zyx, v2.yx, v2.xxx, v3.rgb, v3.bgr, v4.rgba, v4.wzyx, v2.xyxy);
console.log("swiz-oob:", v2.z, v2.w, v2.b, v3.a, v3.rgba, v2.xyz, v3.xr, v3.rgz);

// 6. Indexing, length, len, lenSq.
console.log("index:", v3[0], v3[1], v3[2], v3[3], v3["1"], v3[-1], v2.length, v3.length, v4.length);
console.log("len:", vec2(3, 4).len, vec2(3, 4).lenSq, vec3(1, 2, 2).len, vec3(1, 2, 2).lenSq);

// 7. Destructuring, spread, for-of, Array.from, manual iterator.
const [dx, dy, dz] = vec3(10, 20, 30);
const iterVals = [];
for (const c of vec3(2, 4, 6)) iterVals.push(c);
const it = vec2(4, 5)[Symbol.iterator]();
console.log("iter:", dx, dy, dz, [...v4], iterVals, Math.max(...vec3(3, 9, 5)), Array.from(vec2(7, 8)), it.next(), it.next(), it.next());

// 8. 'in', typeof, Vec.isVec, instanceof, prototype.
console.log("in:",
	"x" in v2, "y" in v2, "z" in v2, "r" in v2, "b" in v2,
	"xy" in v2, "xyz" in v2, 0 in v2, 2 in v2,
	"length" in v2, "len" in v2, "lenSq" in v2, "norm" in v2, "nope" in v2,
	Symbol.iterator in v2
);
console.log("type:",
	typeof v2 === "object",
	Vec.isVec(v2), Vec.isVec(v3), Vec.isVec(v4),
	Vec.isVec([1, 2]), Vec.isVec({ x: 1, y: 2 }), Vec.isVec(null), Vec.isVec(1),
	v2 instanceof Vec, v3 instanceof Vec, v4 instanceof Vec,
	v2 instanceof Object, v2 instanceof Array,
	Object.getPrototypeOf(v2) === Vec.prototype,
	Object.isFrozen(v2)
);

// 9. Prototype methods.
console.log("norm:", vec2(3, 4).norm(), vec3(0, 3, 4).norm(), vec3(0, 0, 0).norm(), vec3(1e-12, 0, 0).norm());
console.log("dot:", vec2(1, 2).dot(vec2(3, 4)), vec3(1, 2, 3).dot(vec3(4, -5, 6)), vec4(1, 2, 3, 4).dot(vec4(1, 1, 1, 1)));
console.log("cross:", vec3(1, 0, 0).cross(vec3(0, 1, 0)), vec3(0, 1, 0).cross(vec3(1, 0, 0)));
console.log("lerp:", vec2(0, 10).lerp(vec2(10, 20), 0), vec2(0, 10).lerp(vec2(10, 20), 0.5), vec2(0, 10).lerp(vec2(10, 20), 1), vec2(0, 10).lerp(vec2(10, 20), 2));
const d0 = vec2(0, 0).damp(vec2(10, 20), 5, 0);
const d1 = vec2(0, 0).damp(vec2(10, 20), 10, 0.1);
const dInf = vec2(0, 0).damp(vec2(10, 20), Infinity, 1);
const expectedT = 1 - Math.exp(-1);
console.log("damp:", d0, Math.abs(d1.x - 10 * expectedT) < 1e-5, Math.abs(d1.y - 20 * expectedT) < 1e-5, dInf);
console.log("dist:", vec2(1, 2).dist(vec2(4, 6)), vec2(1, 2).distSq(vec2(4, 6)), vec3(1, 2, 3).distSq(vec3(4, 6, 3)));
console.log("minmax:",
	vec3(1, 5, 3).min(vec3(4, 2, 3)),
	vec3(1, 5, 3).max(vec3(4, 2, 3)),
	vec3(1, 5, 3).min(2),
	vec3(1, 5, 3).max(4)
);
console.log("clamp:",
	vec3(-2, 0.5, 5).clamp(0, 1),
	vec3(-2, 5, 10).clamp(vec3(0, 1, 2), vec3(1, 4, 8)),
	vec3(-2, 5, 10).clamp(0, vec3(1, 4, 8))
);
console.log("unary:",
	vec3(-1.5, 2.5, -3).abs(),
	vec3(1.7, -1.2, 2).floor(),
	vec3(1.2, -1.7, 2).ceil(),
	vec4(1.4, 1.5, -1.5, -1.6).round()
);
console.log("with:",
	v2.withX(10), v2.withY(20), v3.withZ(30), v4.withW(40), v2,
	throwsType(() => v2.withZ(30), RangeError),
	throwsType(() => v3.withW(40), RangeError)
);
console.log("json:", v3.toArray(), JSON.stringify(v3), JSON.stringify({ pos: v3, uv: vec2(0.5, 0.25) }));

// 10. Immutability and error checks.
console.log("immut:",
	throwsType(() => { v2.x = 99; }, TypeError),
	throwsType(() => { v2[0] = 99; }, TypeError),
	throwsType(() => { v2.foo = 99; }, TypeError)
);
console.log("mismatch:",
	throwsType(() => v2 + v3, TypeError),
	throwsType(() => v2 - v3, TypeError),
	throwsType(() => v2 * v4, TypeError),
	throwsType(() => v3 / v2, TypeError),
	throwsType(() => v2 ** 2, TypeError),
	throwsType(() => v2 | 1, TypeError),
	throwsType(() => v2.dot(v3), TypeError),
	throwsType(() => v2.lerp(v3, 0.5), TypeError),
	throwsType(() => v2.dist(v3), TypeError),
	throwsType(() => v2.min(v3), TypeError),
	throwsType(() => v2.clamp(0, v3), TypeError),
	throwsType(() => v2.cross(v2), TypeError),
	throwsType(() => v3.cross(v2), TypeError),
	throwsType(() => Vec.prototype.norm.call(42), TypeError)
);
