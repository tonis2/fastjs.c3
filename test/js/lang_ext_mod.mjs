// Exported enum + match inside an ES module.
export enum SpellId {
	NONE = 0,
	PARALYZE = 1,
	ENERGY_BOLT = 2,
	HEAL = 3,
}

const name = match (SpellId.ENERGY_BOLT) {
	SpellId.PARALYZE => 'paralyze',
	SpellId.ENERGY_BOLT => 'bolt',
	SpellId.HEAL => 'heal',
	_ => 'none',
};

let total = 0;
for (const i of 1..=4) total += i;
console.log(SpellId.PARALYZE, SpellId.name(SpellId.HEAL), name, total);
