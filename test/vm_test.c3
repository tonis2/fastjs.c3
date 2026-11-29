module fastjs::vm_test;
import std::core::dstring, fastjs::rt, fastjs::compile;

<*
 Run src in vm and return what it printed, in temp memory.
*>
fn String run(Vm* vm, String src)
{
	DString out;
	out.tinit();
	vm.output = &out;
	defer vm.output = null;
	CompileError err;
	Script* script = compile::compile_script(vm, src, "<test>", &err) ?? null;
	if (!script) return string::tformat("SyntaxError: %s", err.message);
	if (catch vm.run_script(script))
	{
		DString msg;
		msg.tinit();
		(void)vm.inspect(vm.exception, &msg, 0, false);
		return string::tformat("Uncaught %s", msg.str_view());
	}
	return out.str_view().trim();
}

fn void garbage_is_collected() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	@pool()
	{
		String out = run(&vm, `
			let keep = 0;
			for (let i = 0; i < 100000; i++) {
				const o = { a: i, b: [i, i + 1], s: "n" + i };
				keep += o.b[1] - o.a;
			}
			console.log(keep);
		`);
		test::eq(out, "100000");
	};
	test::gt(vm.gc_count, 0u);
	// Each iteration leaves ~200 bytes of garbage, about 20 MB in all; the heap must stay well below that.
	test::lt(vm.heap.bytes, 12u * 1024 * 1024);
}

fn void live_data_survives_collection() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	vm.gc_stress = true;
	vm.heap.threshold = 0;
	@pool()
	{
		String out = run(&vm, `
			const objs = [];
			for (let i = 0; i < 2000; i++) objs.push({ id: i, name: "obj" + i, tags: [i % 3] });
			const counters = [];
			for (let i = 0; i < 50; i++) { let n = i; counters.push(() => n++); }
			for (let i = 0; i < 1000; i++) { const junk = { x: [1, 2, 3] }; }
			class Node { constructor(v, next) { this.v = v; this.next = next; } }
			let list = null;
			for (let i = 0; i < 500; i++) list = new Node(i, list);
			let sum = 0;
			for (const o of objs) sum += o.id + o.tags[0];
			let len = 0;
			for (let n = list; n; n = n.next) len++;
			console.log(sum, objs[1999].name, counters[49](), counters[49](), len);
		`);
		test::eq(out, "2000999 obj1999 49 50 500");
	};
	// Every other collection under stress is incremental and spans several safe points.
	test::gt(vm.gc_count, 50u);
}

fn void scripts_share_top_level_bindings() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	@pool()
	{
		test::eq(run(&vm, "let counter = 1; function bump() { return ++counter; }"), "");
		test::eq(run(&vm, "bump(); console.log(counter, bump())"), "2 3");
		// Re-running a script that declares the same names is allowed (hot reload).
		test::eq(run(&vm, "let counter = 10; console.log(counter)"), "10");
	};
}

fn void errors_have_stack_traces() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	@pool()
	{
		String out = run(&vm, "function inner() { throw new TypeError('bad'); }\nfunction outer() { inner(); }\nouter();");
		test::@check(out.starts_with("Uncaught TypeError: bad"), "got %s", out);
		test::@check(out.contains("at inner (<test>:1)"), "got %s", out);
		test::@check(out.contains("at outer (<test>:2)"), "got %s", out);
	};
}

fn void decorator_errors() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	@pool()
	{
		test::eq(run(&vm, "class X { @d constructor() {} }"), "SyntaxError: Decorators are not valid here");
		test::eq(run(&vm, "@d const x = 1;"), "SyntaxError: Decorators are not valid here");
		test::eq(run(&vm, "class X { accessor m() {} }"), "SyntaxError: 'accessor' modifier cannot appear on a method");
		// A decorator is called with this undefined, even as a member, as esbuild and TypeScript do.
		test::eq(run(&vm, "const o = { d(c) { console.log(this === undefined); } }; @o.d class X {}"), "true");
		String out = run(&vm, "class X { @(() => 1) m() {} }");
		test::@check(out.starts_with("Uncaught TypeError: A method decorator's result must be a function or undefined, not 1"), "got %s", out);
		test::eq(run(&vm, "class X { accessor a = 1; } console.log(Object.getOwnPropertyDescriptor(X.prototype, 'a').get.name);"), "get a");
		out = run(&vm, "class X { accessor a = 1; } Object.getOwnPropertyDescriptor(X.prototype, 'a').get.call({});");
		test::@check(out.starts_with("Uncaught TypeError: Cannot read private member from an object whose class did not declare it"), "got %s", out);
	};
}

fn void label_errors() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	@pool()
	{
		test::eq(run(&vm, "x: for (;;) { break y; }"), "SyntaxError: Undefined label 'y'");
		test::eq(run(&vm, "x: { continue x; }"), "SyntaxError: Illegal continue statement: 'x' does not denote an iteration statement");
		test::eq(run(&vm, "x: x: ;"), "SyntaxError: Label 'x' has already been declared");
		test::eq(run(&vm, "x: { x: ; }"), "SyntaxError: Label 'x' has already been declared");
		test::eq(run(&vm, "x: { for (;;) break x; } console.log('ok');"), "ok");
	};
}

fn void weak_collections_reclaim_garbage() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	@pool()
	{
		String out = run(&vm, `
			const wm = new WeakMap();
			const ws = new WeakSet();
			const live = [];
			for (let i = 0; i < 50; i++) {
				const k = { id: i };
				live.push(k);
				wm.set(k, { doubled: i * 2 });
				ws.add(k);
			}
			for (let i = 0; i < 20000; i++) {
				const dead = { n: i };
				// Cyclic value pointing back at its own weak key must still be collected.
				wm.set(dead, { back: dead, junk: [i, i + 1, i + 2, i + 3] });
				ws.add(dead);
			}
			let sum = 0;
			let present = 0;
			for (const k of live) {
				sum += wm.get(k).doubled;
				if (ws.has(k)) present++;
			}
			console.log(sum, present);
		`);
		test::eq(out, "2450 50");
	};
	test::gt(vm.gc_count, 0u);
	// 20,000 dead cyclic entries would take many megabytes if not collected and pruned.
	test::lt(vm.heap.bytes, 12u * 1024 * 1024);
}

fn void weak_ephemerons_under_gc_stress() @test
{
	Vm vm;
	vm.init()!!;
	defer vm.free();
	vm.gc_stress = true;
	vm.heap.threshold = 0;
	@pool()
	{
		String out = run(&vm, `
			const root = { tag: "root" };
			const symKey = Symbol("live");
			const otherKey = { tag: "other" };
			const wm1 = new WeakMap();
			const wm2 = new WeakMap();
			const wm3 = new WeakMap();
			const outer = new WeakMap();
			const ws = new WeakSet();
			{
				const k2 = { step: 2 };
				const k3 = { step: 3 };
				wm1.set(root, k2);
				wm2.set(k2, k3);
				wm3.set(k3, { answer: 42 });
				// Inner WeakMap reachable only as a value of outer.
				const inner = new WeakMap();
				inner.set(otherKey, { nested: "yes" });
				outer.set(root, inner);
				wm1.set(symKey, { fromSym: 7 });
				ws.add(root);
			}
			for (let i = 0; i < 600; i++) {
				const k = { i };
				wm1.set(k, { back: k, arr: [i, i + 1] });
				ws.add(k);
				if (i % 3 === 0) {
					wm1.delete(k);
					ws.delete(k);
				}
			}
			const leaf = wm3.get(wm2.get(wm1.get(root)));
			const nested = outer.get(root).get(otherKey);
			console.log(leaf.answer, nested.nested, wm1.get(symKey).fromSym, ws.has(root));
		`);
		test::eq(out, "42 yes 7 true");
	};
	test::gt(vm.gc_count, 20u);
}
