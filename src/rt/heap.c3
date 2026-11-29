module fastjs::rt;
import std::collections::list;

excuse OUT_OF_MEMORY;

<*
 Owns every garbage-collected allocation, and the table of interned property-key strings.
*>
struct Heap
{
	// Everything except shapes, newest first.
	GcHeader* all;
	// Shapes, kept apart so the collector can fix transition lists without walking every object.
	GcHeader* shapes;
	// What the last collection marked and hasn't finished sweeping yet (see Vm.sweep_step).
	GcHeader* unswept;
	GcHeader** sweep_link;
	// Blocks allocated since the sweep last ran: sweeping is paid for by allocating.
	uint sweep_credit;
	// Blocks swept per block allocated: set after each mark so the sweep is done before the
	// next mark has to start, which would otherwise finish it in one pause.
	uint sweep_ratio;
	// Blocks on the heap, shapes included.
	usz blocks;
	// Everything the engine owns: GC blocks plus the memory they own outside themselves (slots,
	// elements, tables, buffer data). See extra_size.
	usz bytes;
	// Bytes of the last collection's garbage not swept yet; they don't count toward the next one.
	usz dead_pending;
	// Collect at the next safe point once bytes (less dead_pending) reach this.
	usz threshold;
	// 0 means no limit.
	usz limit;
	// What the last collection found live, and whether that alone was at the limit.
	usz live;
	bool at_limit;
	// Incremental marking is in progress: allocations start gray, and stores into marked blocks
	// put them back on the gray stack (see gc.c3).
	bool marking;
	// The memory limit asked for a whole collection at the next safe point.
	bool urgent;
	MarkStack gray;
	usz marked_live;
	// Shapes the last mark found dead, kept until no inline cache can point at them any more
	// (the cache scan is lazy, like the sweep; see Vm.scan_ics).
	GcHeader* doomed;
	// Poison freed blocks (under --gc-stress), so a use after free crashes where it happens.
	bool poison;
	usz freed;
	// Open addressing on the string hash; null marks a free slot. Atoms are never collected yet.
	JsString*[] atoms;
	usz atom_count;
	// Small blocks come from pages, one free list per size class (see block_alloc).
	GcHeader*[SIZE_CLASSES] free_lists;
	char* page_next;
	char* page_end;
	// As libc returned them, so they can be given back.
	List {char*} pages;
	// The top byte libc tags heap pointers with, kept off GC blocks (see untagged).
	ulong ptr_tag;
	// Shape-tree root for objects with a null prototype.
	Shape* null_root;
}

<*
 @require limit == 0 || limit >= 4096 : "Limit too small to be useful"
*>
fn void Heap.init(&self, usz limit = 0)
{
	*self = { .limit = limit, .sweep_ratio = 2 };
	self.atoms = mem::new_array(JsString*, 256);
	self.gray.stack.init(mem, 256);
	self.gray.weak_maps.init(mem, 16);
	self.pages.init(mem);
}

<*
 Free every allocation, reachable or not.
*>
fn void Heap.free(&self)
{
	growth = 0;
	foreach (list : (GcHeader*[4]){ self.all, self.shapes, self.unswept, self.doomed })
	{
		GcHeader* h = list;
		while (h)
		{
			GcHeader* next = h.next;
			finalize(h);
			if (h.size > MAX_SMALL_BLOCK) free(self.tagged(h));
			h = next;
		}
	}
	free(self.atoms);
	self.gray.stack.free();
	self.gray.weak_maps.free();
	foreach (page : self.pages) free(page);
	self.pages.free();
	*self = {};
}

// Memory that objects grew or released outside their blocks since the heap last looked. Growth
// sites (slots, elements, tables) don't know their heap, so they count here and the heap folds it
// in at its next allocation or collection.
tlocal sz growth;

<*
 Count bytes an object took (or gave back, when negative) outside its GC block.
*>
fn void account(sz delta) @inline
{
	growth += delta;
}

fn void Heap.take_growth(&self) @inline
{
	self.bytes += (usz)growth;
	growth = 0;
}

<*
 A zeroed block of size bytes whose first field is a GcHeader of the given kind.

 @require size >= GcHeader::size : "Block smaller than its header"
 @require size <= uint::max : "Block too large"
 @return? OUT_OF_MEMORY
*>
fn void*? Heap.alloc(&self, HeapKind kind, usz size)
{
	self.take_growth();
	if (self.limit && self.bytes + size > self.limit) self.make_room(size)!;
	GcHeader* h = self.block_alloc(size);
	h.kind = kind;
	h.size = (uint)size;
	if (kind == SHAPE)
	{
		h.next = self.shapes;
		self.shapes = h;
	}
	else
	{
		h.next = self.all;
		self.all = h;
	}
	self.bytes += size;
	self.blocks++;
	self.sweep_credit++;
	if (self.marking)
	{
		h.marked = true;
		h.flags = GC_GRAY;
		self.gray.stack.push(h);
	}
	return h;
}

<*
 The atom with the same contents as s: an existing one, or s itself, which becomes the atom.

 @param [&inout] s : "String to intern"
 @return? OUT_OF_MEMORY
*>
fn JsString* Heap.intern(&self, JsString* s)
{
	if (s.atom) return s;
	// Atoms are never swept and so never traced: one must own its units.
	if (s.buffered())
	{
		JsString* copy = s.wide ? self.string_from_units(s.wide_units()) ?? null : self.string_from_latin1(s.narrow_units()) ?? null;
		if (copy) s = copy;
	}
	uint hash = s.hash_code();
	usz mask = self.atoms.len - 1;
	usz i = hash & mask;
	while (JsString* a = self.atoms[i])
	{
		if (a.hash == hash && a.equals(s)) return a;
		i = (i + 1) & mask;
	}
	s.atom = true;
	self.atoms[i] = s;
	if (++self.atom_count * 2 > self.atoms.len) self.grow_atoms();
	return s;
}

fn void Heap.grow_atoms(&self)
{
	JsString*[] old = self.atoms;
	self.atoms = mem::new_array(JsString*, old.len * 2);
	usz mask = self.atoms.len - 1;
	foreach (a : old)
	{
		if (!a) continue;
		usz i = a.hash & mask;
		while (self.atoms[i]) i = (i + 1) & mask;
		self.atoms[i] = a;
	}
	free(old);
}

<*
 The atom for a UTF-8 name.

 @return? OUT_OF_MEMORY
*>
fn JsString*? Heap.atom(&self, String name)
{
	return self.intern(self.string_from_utf8(name)!);
}

fn void Heap.release_block(&self, GcHeader* h)
{
	self.bytes -= h.size + extra_size(h);
	self.blocks--;
	finalize(h);
	usz size = h.size;
	if (self.poison) mem::set(h, 0xEE, (sz)size);
	self.block_free(h, size);
	self.freed++;
}

<*
 Sweep up to `budget` blocks of the last collection. Returns whether the sweep is done.
*>
fn bool Heap.sweep_step(&self, uint budget = SWEEP_SLICE)
{
	GcHeader** link = self.sweep_link;
	if (!link) return true;
	while (budget-- > 0)
	{
		GcHeader* h = *link;
		if (!h)
		{
			// Done: the survivors go back in front of everything allocated since.
			*link = self.all;
			self.all = self.unswept;
			self.unswept = null;
			self.sweep_link = null;
			self.dead_pending = 0;
			return true;
		}
		// Atoms are permanent until the atom table becomes weak.
		if (h.marked || (h.kind == STRING && ((JsString*)h).atom))
		{
			h.marked = false;
			h.flags = 0;
			link = &h.next;
			continue;
		}
		*link = h.next;
		usz size = h.size + extra_size(h);
		self.dead_pending = self.dead_pending > size ? self.dead_pending - size : 0;
		self.release_block(h);
	}
	self.sweep_link = link;
	return false;
}

fn void Heap.finish_sweep(&self)
{
	while (!self.sweep_step(uint::max)) {}
}

<*
 Room for size more bytes over the limit. Collecting can't happen here, since callers hold
 unrooted pointers: finish the last collection's sweep, then let the heap run over by an eighth
 of the limit and ask for a collection at the next safe point. Past that headroom it fails.

 @return? OUT_OF_MEMORY
*>
fn void? Heap.make_room(&self, usz size)
{
	self.finish_sweep();
	if (self.bytes + size <= self.limit) return;
	if (self.bytes + size > self.limit + self.limit / 8)
	{
		// Whatever the script drops while handling the error is collected at the next safe point.
		self.threshold = 0;
		self.urgent = true;
		return OUT_OF_MEMORY~;
	}
	// After a collection that found the heap full, only ask again once enough was allocated
	// since for it to have a chance; asking at every allocation would collect at every one.
	if (!self.at_limit || self.bytes - self.live >= self.limit / 16)
	{
		self.threshold = 0;
		self.urgent = true;
	}
}

<*
 The write barrier: block p was just changed. While marking, a block that was already marked
 goes back on the gray stack, so what was stored into it gets traced.
*>
fn void Heap.touch(&self, void* p) @inline
{
	if (self.marking && p) self.regray(p);
}

fn void Heap.touch_value(&self, Value v) @inline
{
	if (self.marking && v.is_heap()) self.regray(v.as_pointer());
}

fn void Heap.regray(&self, GcHeader* h)
{
	if (!h.marked || (h.flags & GC_GRAY)) return;
	h.flags |= GC_GRAY;
	self.gray.stack.push(h);
}

// ---- the block allocator ----
//
// Blocks of up to MAX_SMALL_BLOCK bytes are carved from 64 KiB pages, rounded up to a multiple
// of 16, and a freed one goes on its size class's free list (linked through GcHeader.next) for
// the next allocation of that size. Bigger blocks are calloc'd. Pages are kept until the heap
// is freed. Strings, boxes, shapes and most objects are small, so allocating and sweeping them
// no longer goes through malloc and free.

const usz MAX_SMALL_BLOCK = 256;
const usz SIZE_CLASSES = MAX_SMALL_BLOCK / 16;
const usz PAGE_SIZE = 64 * 1024;

fn usz size_class(usz size) @inline => (size + 15) / 16 - 1;

// Android's libc tags heap pointers in their top byte, which a Value has no room for: the
// pointer unboxed from a Value would differ from the one kept in a field. So GC blocks are
// kept untagged, and get the tag back before free.
const bool HEAP_TAGS = env::ANDROID && env::AARCH64;
const ulong TOP_BYTE = 0xFF00_0000_0000_0000;

fn void* strip_top_byte(void* p) @inline => (void*)(uptr)((ulong)(uptr)p & ~TOP_BYTE);
fn void* with_top_byte(void* p, ulong tag) @inline => (void*)(uptr)((ulong)(uptr)p | tag);

<*
 A pointer straight from libc, with its tag remembered and taken off.
*>
fn void* Heap.untagged(&self, void* p) @inline
{
	$if HEAP_TAGS:
		ulong tag = (ulong)(uptr)p & TOP_BYTE;
		// One tag for every block is what lets free put it back; memory tagging breaks that.
		if (self.blocks > 0 && tag != self.ptr_tag) abort("fastjs: libc changed its heap pointer tag");
		self.ptr_tag = tag;
		return strip_top_byte(p);
	$else
		return p;
	$endif
}

<*
 A GC block's pointer as libc handed it out, for free.
*>
fn void* Heap.tagged(&self, void* p) @inline
{
	$if HEAP_TAGS:
		return with_top_byte(p, self.ptr_tag);
	$else
		return p;
	$endif
}

<*
 A zeroed block of at least size bytes.
*>
fn GcHeader* Heap.block_alloc(&self, usz size)
{
	if (size > MAX_SMALL_BLOCK) return (GcHeader*)self.untagged(mem::calloc((sz)size));
	usz c = size_class(size);
	GcHeader* h = self.free_lists[c];
	usz rounded = (c + 1) * 16;
	if (h)
	{
		self.free_lists[c] = h.next;
		mem::clear(h, (sz)rounded);
		return h;
	}
	if (self.page_next + rounded > self.page_end)
	{
		// What is left of the old page goes on the free lists rather than to waste.
		self.spill_page();
		char* page = mem::calloc(PAGE_SIZE);
		self.pages.push(page);
		self.page_next = self.untagged(page);
		self.page_end = self.page_next + PAGE_SIZE;
	}
	h = (GcHeader*)self.page_next;
	self.page_next += (sz)rounded;
	return h;
}

fn void Heap.block_free(&self, GcHeader* h, usz size)
{
	if (size > MAX_SMALL_BLOCK)
	{
		free(self.tagged(h));
		return;
	}
	usz c = size_class(size);
	h.next = self.free_lists[c];
	self.free_lists[c] = h;
}

fn void Heap.spill_page(&self)
{
	while (self.page_next && self.page_next + 16 <= self.page_end)
	{
		usz left = (usz)(self.page_end - self.page_next);
		usz take = min(left, MAX_SMALL_BLOCK) / 16 * 16;
		GcHeader* h = (GcHeader*)self.page_next;
		self.page_next += (sz)take;
		h.next = self.free_lists[take / 16 - 1];
		self.free_lists[take / 16 - 1] = h;
	}
}
