// Game-math builtins & MATH_OP intrinsics (both direct intrinsic calls and dynamic/shadowed calls).
const approx = (a, b, eps = 1e-6) => Math.abs(a - b) <= eps;

console.log('clamp:', Math.clamp(5, 0, 10), Math.clamp(-3, 0, 10), Math.clamp(15, 0, 10), Number.isNaN(Math.clamp(NaN, 0, 1)));
console.log('lerp:', Math.lerp(10, 20, 0), Math.lerp(10, 20, 0.25), Math.lerp(10, 20, 1));
console.log('damp:', approx(Math.damp(0, 10, 5, 0), 0), approx(Math.damp(0, 10, 5, 1), 10 * (1 - Math.exp(-5))), approx(Math.damp(10, 10, 5, 0.1), 10));
console.log('angleDiff:',
	approx(Math.angleDiff(0, 0), 0),
	approx(Math.angleDiff(0, Math.PI), Math.PI),
	approx(Math.angleDiff(0, -Math.PI), Math.PI),
	approx(Math.angleDiff(3.0, -3.0), 2 * Math.PI - 6.0),
	approx(Math.angleDiff(-3.0, 3.0), -(2 * Math.PI - 6.0)),
	approx(Math.angleDiff(0, 3 * Math.PI), Math.PI)
);
console.log('smoothstep:', Math.smoothstep(0, 1, -1), Math.smoothstep(0, 1, 0), Math.smoothstep(0, 1, 0.5), Math.smoothstep(0, 1, 1), Math.smoothstep(0, 1, 2));
console.log('fract:', approx(Math.fract(3.75), 0.75), approx(Math.fract(-0.25), 0.75), Math.fract(4));
console.log('consts:', approx(Math.TAU, 2 * Math.PI), approx(180 * Math.DEG2RAD, Math.PI), approx(Math.PI * Math.RAD2DEG, 180));

// Dynamic (non-intrinsic) invocation via function reference must match intrinsic behavior.
const fnClamp = Math.clamp;
const fnLerp = Math.lerp;
const fnAngle = Math.angleDiff;
const fnSmooth = Math.smoothstep;
const fnDamp = Math.damp;
const fnFract = Math.fract;
console.log('dynamic:', fnClamp(12, 0, 5), fnLerp(2, 6, 0.5), approx(fnAngle(3.0, -3.0), 2 * Math.PI - 6.0), fnSmooth(0, 1, 0.5), approx(fnDamp(0, 10, 2, 0.5), 10 * (1 - Math.exp(-1))), approx(fnFract(2.25), 0.25));

// Shadowed local `Math` must NOT trigger the global intrinsic!
function shadowed() {
	const Math = { clamp: () => 999, floor: () => -42 };
	return [Math.clamp(1, 2, 3), Math.floor(3.9)];
}
console.log('shadowed:', shadowed().join(','));

// Intrinsic edge cases: -0, NaN, int fast paths.
console.log('edge:', 1 / Math.min(-0, 0), 1 / Math.max(-0, 0), Number.isNaN(Math.min(1, NaN)), Number.isNaN(Math.max(NaN, 1)), Math.abs(-2147483648), Math.hypot(3, 4));
