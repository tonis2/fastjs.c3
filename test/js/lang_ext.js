// fastjs extensions: enum, match (jump-table & general), and for (.. of a..b / a..=b).

enum AnimState {
	IDLE,
	WALK,
	RUN,
	ATTACK = 10,
	CAST,
	HIT,
}

enum Flags {
	NONE = 0,
	SHEARED = 1 << 0,
	PARALYZED = 1 << 1,
	CASTING = 1 << 2,
	DEAD = 1 << 3,
	BUSY = PARALYZED | CASTING,
}

console.log('enum vals:', AnimState.IDLE, AnimState.WALK, AnimState.RUN, AnimState.ATTACK, AnimState.CAST, AnimState.HIT);
console.log('enum flags:', Flags.SHEARED, Flags.PARALYZED, Flags.CASTING, Flags.DEAD, Flags.BUSY);
console.log('enum name:', AnimState.name(0), AnimState.name(10), AnimState.name(11), AnimState.name(99));
console.log('enum keys:', Object.keys(AnimState).join(','));
let enumFrozen = false;
try { AnimState.IDLE = 5; } catch (e) { enumFrozen = true; }
console.log('enum frozen:', enumFrozen);

// Dense enum/int match (compiles to O(1) SWITCH_TABLE).
function animLabel(a) {
	return match (a) {
		AnimState.IDLE => 'stand',
		AnimState.WALK, AnimState.RUN => 'move',
		AnimState.ATTACK => 'swing',
		AnimState.CAST => 'spell',
		AnimState.HIT => 'hurt',
		_ => 'other',
	};
}
console.log('match enum:', animLabel(0), animLabel(1), animLabel(2), animLabel(10), animLabel(11), animLabel(12), animLabel(99), animLabel('0'));

// General match (strings & expressions) + unmatched returning undefined + block arms + statement form.
function kindScore(k) {
	return match (k) {
		'wolf' => 10,
		'goblin', 'orc' => 20,
		_ => 1,
	};
}
console.log('match str:', kindScore('wolf'), kindScore('goblin'), kindScore('orc'), kindScore('sheep'));

const noDefault = match (42) {
	1 => 'one',
	2 => 'two',
};
console.log('match none:', noDefault);

let side = [];
match (2) {
	1 => { side.push('one'); }
	2 => { side.push('two'); }
	_ => { side.push('other'); }
}
console.log('match stmt:', side.join(','));

// String.prototype.match must still work!
console.log('re match:', 'hello123'.match(/\d+/)[0]);

// Numeric range loops: exclusive (..) and inclusive (..=).
let excl = [];
for (const i of 0..5) excl.push(i);
console.log('range ..:', excl.join(','));

let incl = [];
for (const i of 0..=5) incl.push(i);
console.log('range ..=:', incl.join(','));

let emptyCount = 0;
for (const i of 5..5) emptyCount++;
for (const i of 5..2) emptyCount++;
let single = [];
for (const i of 5..=5) single.push(i);
console.log('range edge:', emptyCount, single.join(','));

// continue, break, labeled break, closure capture per iteration.
let odds = [];
for (const i of 0..10) {
	if (i % 2 === 0) continue;
	if (i > 7) break;
	odds.push(i);
}
console.log('range ctrl:', odds.join(','));

let fns = [];
for (const i of 1..=4) fns.push(() => i * 10);
console.log('range capture:', fns.map((f) => f()).join(','));

let hit = '';
outer: for (const x of 0..4) {
	for (const y of 0..4) {
		if (x === 2 && y === 1) {
			hit = `${x},${y}`;
			break outer;
		}
	}
}
console.log('range label:', hit);

// Standard JS `1..toString()` must still parse as `(1.).toString()`.
console.log('dot compat:', 1..toString());
