// Declarative `struct Name { field: type }` syntax compiling to packed Struct pools.
struct Bolt {
	pos: vec3,
	vel: vec3,
	t: f32,
	life: f32,
	active: bool,
}

console.log('meta:', Bolt.name, Bolt.stride, Bolt.offsetOf('pos'), Bolt.offsetOf('vel'), Bolt.offsetOf('t'), Bolt.offsetOf('active'));

const pool = Bolt.array(4);
for (const i of 0..4) {
	const b = pool.at(i);
	b.pos = vec3(i, 1, i * 2);
	b.vel = vec3(0.5, 0, -1);
	b.t = 0;
	b.life = 1.5;
	b.active = (i % 2) === 0;
}

// Simulate 1 step using vec3 arithmetic + Math.clamp over the packed pool!
const dt = 0.5;
pool.forEach((b) => {
	if (!b.active) return;
	b.pos = b.pos + b.vel * dt;
	b.t = Math.clamp(b.t + dt, 0, b.life);
});

for (const i of 0..4) {
	const b = pool.at(i);
	console.log(i, b.active, b.pos.toString(), b.t);
}
