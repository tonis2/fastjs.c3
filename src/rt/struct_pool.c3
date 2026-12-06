<*
 Packed data-oriented Struct, StructView, and StructArray runtime pools for fastjs.

 Struct.define(name, schema) builds a fixed C-aligned binary layout. `.array(n)` allocates one
 contiguous ArrayBuffer for all n records with zero per-element GC objects, and `.at(i)` /
 `.forEach(fn)` reuse a single cached JsStructView cursor for zero-allocation hot loops.
*>
module fastjs::rt;
import std::math, std::collections::list;

<* Maximum byte stride of a single packed struct record (16 MiB). *>
const uint MAX_STRUCT_STRIDE = 1u << 24;

<* Maximum total byte length of a StructArray backing buffer (2 GiB). *>
const ulong MAX_STRUCT_ARRAY_BYTES = 1UL << 31;

<* Returned when a field type name does not match any StructFieldKind. *>
excuse UNKNOWN_FIELD_KIND;

<* Scalar and vector storage kinds supported by packed Struct definitions. *>
enum StructFieldKind : char (String name, uint size, uint align)
{
	BOOL { "bool", 1, 1 },
	I8   { "i8",   1, 1 },
	U8   { "u8",   1, 1 },
	I16  { "i16",  2, 2 },
	U16  { "u16",  2, 2 },
	I32  { "i32",  4, 4 },
	U32  { "u32",  4, 4 },
	F32  { "f32",  4, 4 },
	F64  { "f64",  8, 8 },
	VEC2 { "vec2", 8, 4 },
	VEC3 { "vec3", 12, 4 },
	VEC4 { "vec4", 16, 4 },
}

<* One field entry inside a packed JsStructType layout. *>
struct StructField
{
	<* Interned atom string key naming this field. *>
	Value key;
	<* Binary storage type, byte size, and natural alignment. *>
	StructFieldKind kind;
	<* Byte offset from the start of a packed record. *>
	uint offset;
}

<* Packed record schema object created by Struct.define or struct declarations. *>
struct JsStructType
{
	<* Base JS object header (ObjectKind.STRUCT_TYPE). *>
	inline JsObject object;
	<* Owned type name copy on the C3 heap, freed in finalize(). *>
	String name;
	<* Owned field descriptor array on the C3 heap, freed in finalize(); bytes accounted to GC. *>
	StructField* fields;
	<* Number of entries in `fields`. *>
	uint field_count;
	<* Byte stride of one packed record, rounded up to max_align (>= 1). *>
	uint stride;
	<* Maximum natural alignment across all fields (>= 1). *>
	uint max_align;
	<* Monotonic per-VM identifier used by STRUCT_FIELD inline caches. *>
	uint id;
}

<* Direct read/write view over one packed struct record inside an ArrayBuffer. *>
struct JsStructView
{
	<* Base JS object header (ObjectKind.STRUCT_VIEW). *>
	inline JsObject object;
	<* Record schema, traced by the GC. *>
	JsStructType* stype;
	<* Backing ArrayBuffer, traced by the GC. *>
	JsArrayBuffer* buffer;
	<* Borrowed pointer to `buffer.data + byte_offset`; null if the buffer was detached. *>
	char* data;
	<* Byte offset of this record within `buffer`. *>
	uint byte_offset;
}

<* Contiguous array of packed struct records backed by a single ArrayBuffer. *>
struct JsStructArray
{
	<* Base JS object header (ObjectKind.STRUCT_ARRAY). *>
	inline JsObject object;
	<* Element schema, traced by the GC. *>
	JsStructType* stype;
	<* Backing ArrayBuffer, traced by the GC. *>
	JsArrayBuffer* buffer;
	<* Borrowed pointer to `buffer.data + byte_offset`; null if empty with null buffer or detached. *>
	char* data;
	<* Byte offset of element 0 within `buffer`. *>
	uint byte_offset;
	<* Number of packed records in this array. *>
	uint length;
	<* Single reusable cursor view for zero-allocation `.at(i)` and `.forEach()`, traced by the GC. *>
	JsStructView* cursor;
}

// ---- Lifecycle & Layout ----

<*
 Release external heap memory owned by this struct type. Called during GC finalization.
*>
fn void JsStructType.finalize(&self)
{
	if (self.name.len) free(self.name);
	free(self.fields);
	self.name = "";
	self.fields = null;
	self.field_count = 0;
}

<*
 External bytes owned by this struct type outside its GC block, matching `account`.

 @return "Externally allocated bytes for fields and name"
*>
fn usz JsStructType.extra_size(&self)
{
	usz fields_bytes = self.fields ? (usz)self.field_count * StructField::size : 0;
	return fields_bytes + self.name.len;
}

<*
 Parse a StructFieldKind from its canonical type name (e.g. `"f32"`, `"vec3"`).

 @param [in] name : "Field type name"

 @return "Matching StructFieldKind"
 @return? UNKNOWN_FIELD_KIND
*>
fn StructFieldKind? parse_struct_field_kind(String name)
{
	foreach (kind : StructFieldKind::values)
	{
		if (kind.name == name) return kind;
	}
	return UNKNOWN_FIELD_KIND~;
}

<*
 Look up a field descriptor by its canonical interned atom key.

 @param key : "Canonical property key"

 @return "Pointer to the matching StructField, or null if absent"
*>
fn StructField* JsStructType.find_field(&self, Value key) @inline
{
	if (!key.is_string()) return null;
	StructField* fields = self.fields;
	uint n = self.field_count;
	for (uint i = 0; i < n; i++)
	{
		if (fields[i].key == key) return &fields[i];
	}
	return null;
}

<*
 Create a packed JsStructType from explicit field names and kinds, computing natural alignment and stride.

 @param [in] name : "Struct type name"
 @param [in] field_names : "Field names in declaration order"
 @param [in] field_kinds : "Storage kinds matching field_names"
 @require field_names.len == field_kinds.len : "Field names and kinds must have equal length"

 @return "The newly allocated JsStructType, owned by the GC heap"
 @return? THROWN
*>
fn JsStructType*? Vm.define_struct_type(&self, String name, String[] field_names, StructFieldKind[] field_kinds)
{
	sz count = field_names.len;
	if ((usz)count > uint::max) return self.throw_error(RANGE_ERROR, "Struct '%s' has too many fields", name)~;
	@pool()
	{
		Value[] keys = count ? mem::temp_array(Value, count) : {};
		uint[] offsets = count ? mem::temp_array(uint, count) : {};
		ulong offset = 0;
		uint max_align = 1;
		for (sz i = 0; i < count; i++)
		{
			Value key = self.atom_value(field_names[i]) ?? self.oom()~!;
			for (sz j = 0; j < i; j++)
			{
				if (keys[j] == key)
				{
					return self.throw_error(TYPE_ERROR, "Duplicate field '%s' in struct '%s'", field_names[i], name)~;
				}
			}
			keys[i] = key;
			StructFieldKind kind = field_kinds[i];
			if (kind.align > max_align) max_align = kind.align;
			ulong mask = (ulong)kind.align - 1;
			offset = (offset + mask) & ~mask;
			if (offset + kind.size > MAX_STRUCT_STRIDE)
			{
				return self.throw_error(RANGE_ERROR, "Struct '%s' exceeds maximum byte stride", name)~;
			}
			offsets[i] = (uint)offset;
			offset += kind.size;
		}
		ulong align_mask = (ulong)max_align - 1;
		ulong stride_u64 = offset > 0 ? ((offset + align_mask) & ~align_mask) : 1;
		if (stride_u64 > MAX_STRUCT_STRIDE)
		{
			return self.throw_error(RANGE_ERROR, "Struct '%s' exceeds maximum byte stride", name)~;
		}
		usz extra = (usz)count * StructField::size + name.len;
		if (usz limit = self.heap.limit)
		{
			self.heap.take_growth();
			if (self.heap.bytes + extra > limit && @catch(self.heap.make_room(extra)))
			{
				return self.oom()~;
			}
		}
		JsStructType* st = (JsStructType*)self.heap.new_object(self.struct_type_proto, STRUCT_TYPE, JsStructType::size) ?? self.oom()~!;
		st.id = ++self.next_struct_type_id;
		st.name = name.len ? name.copy(mem) : "";
		if (st.name.len) account((sz)st.name.len);
		if (count > 0)
		{
			st.fields = mem::new_array(StructField, count).ptr;
			st.field_count = (uint)count;
			account(count * (sz)StructField::size);
			for (sz i = 0; i < count; i++)
			{
				st.fields[i] = { .key = keys[i], .kind = field_kinds[i], .offset = offsets[i] };
			}
		}
		st.stride = (uint)stride_u64;
		st.max_align = max_align;
		self.heap.touch(st);
		return st;
	};
}

<*
 Allocate a JsStructView bound to one packed record at `byte_offset` inside `buffer`.

 @param [&inout] stype : "Struct schema describing the record layout"
 @param [&inout] buffer : "Backing ArrayBuffer"
 @param byte_offset : "Byte offset of the record inside buffer"

 @return "The newly allocated JsStructView, owned by the GC heap"
 @return? THROWN
*>
fn JsStructView*? Vm.new_struct_view(&self, JsStructType* stype, JsArrayBuffer* buffer, uint byte_offset)
{
	JsStructView* view = (JsStructView*)self.heap.new_object(self.struct_view_proto, STRUCT_VIEW, JsStructView::size) ?? self.oom()~!;
	view.stype = stype;
	view.buffer = buffer;
	view.byte_offset = byte_offset;
	view.data = buffer.data ? buffer.data + byte_offset : null;
	return view;
}

<*
 Allocate a JsStructArray viewing `length` contiguous records starting at `byte_offset` inside `buffer`.

 @param [&inout] stype : "Element struct schema"
 @param [&inout] buffer : "Backing ArrayBuffer"
 @param byte_offset : "Byte offset of element 0 inside buffer"
 @param length : "Number of packed records"

 @return "The newly allocated JsStructArray, owned by the GC heap"
 @return? THROWN
*>
fn JsStructArray*? Vm.new_struct_array(&self, JsStructType* stype, JsArrayBuffer* buffer, uint byte_offset, uint length)
{
	JsStructArray* arr = (JsStructArray*)self.heap.new_object(self.struct_array_proto, STRUCT_ARRAY, JsStructArray::size) ?? self.oom()~!;
	arr.stype = stype;
	arr.buffer = buffer;
	arr.byte_offset = byte_offset;
	arr.length = length;
	arr.data = buffer.data ? buffer.data + byte_offset : null;
	return arr;
}

<*
 Rebind and return an array's single cached cursor view at `index` (allocates once lazily, then zero-alloc).

 @param [&inout] arr : "Target StructArray"
 @param index : "Element index to bind"
 @require index < arr.length : "Cursor index out of bounds"

 @return "The array's pooled cursor view bound to element `index`"
 @return? THROWN
*>
fn JsStructView*? Vm.struct_array_cursor(&self, JsStructArray* arr, uint index)
{
	uint off = arr.byte_offset + index * arr.stype.stride;
	JsStructView* c = arr.cursor;
	if (!c)
	{
		c = self.new_struct_view(arr.stype, arr.buffer, off)!;
		arr.cursor = c;
		self.heap.touch(arr);
		return c;
	}
	c.buffer = arr.buffer;
	c.byte_offset = off;
	c.data = arr.data ? arr.data + (usz)index * arr.stype.stride : null;
	return c;
}

// ---- Direct Packed Field Access (Unaligned-Safe) ----

<*
 Read a single field from raw record memory using unaligned-safe copies.

 @param [&in] rec : "Pointer to byte 0 of the packed record"
 @param [&in] field : "Field descriptor giving kind and offset"

 @return "Decoded JS Value (fresh JsVec for vec2/vec3/vec4)"
 @return? THROWN
*>
fn Value? Vm.struct_read_field(&self, char* rec, StructField* field)
{
	char* p = rec + field.offset;
	switch (field.kind)
	{
		case BOOL:
			return boolean(*p != 0);
		case I8:
			ichar v;
			mem::copy(&v, p, 1);
			return integer((int)v);
		case U8:
			return integer((int)*p);
		case I16:
			short v;
			mem::copy(&v, p, short::size);
			return integer((int)v);
		case U16:
			ushort v;
			mem::copy(&v, p, ushort::size);
			return integer((int)v);
		case I32:
			int v;
			mem::copy(&v, p, int::size);
			return integer(v);
		case U32:
			uint v;
			mem::copy(&v, p, uint::size);
			return number((double)v);
		case F32:
			float v;
			mem::copy(&v, p, float::size);
			return number((double)v);
		case F64:
			double v;
			mem::copy(&v, p, double::size);
			return number(v);
		case VEC2:
			float[2] raw;
			mem::copy(&raw, p, 8);
			return vec_value(self.heap.new_vec(2, { raw[0], raw[1], 0.0f, 0.0f }) ?? self.oom()~!);
		case VEC3:
			float[3] raw;
			mem::copy(&raw, p, 12);
			return vec_value(self.heap.new_vec(3, { raw[0], raw[1], raw[2], 0.0f }) ?? self.oom()~!);
		case VEC4:
			float[4] raw;
			mem::copy(&raw, p, 16);
			return vec_value(self.heap.new_vec(4, { raw[0], raw[1], raw[2], raw[3] }) ?? self.oom()~!);
	}
}

<*
 Write a JS value into raw record memory using unaligned-safe copies.

 @param [&out] rec : "Pointer to byte 0 of the packed record"
 @param [&in] field : "Field descriptor giving kind and offset"
 @param val : "JS value to coerce and store"

 @return? THROWN
*>
fn void? Vm.struct_write_field(&self, char* rec, StructField* field, Value val)
{
	char* p = rec + field.offset;
	switch (field.kind)
	{
		case BOOL:
			*p = truthy(val) ? 1 : 0;
		case I8:
			ichar v = (ichar)self.to_int32(val)!;
			mem::copy(p, &v, 1);
		case U8:
			*p = (char)self.to_int32(val)!;
		case I16:
			short v = (short)self.to_int32(val)!;
			mem::copy(p, &v, short::size);
		case U16:
			ushort v = (ushort)self.to_int32(val)!;
			mem::copy(p, &v, ushort::size);
		case I32:
			int v = self.to_int32(val)!;
			mem::copy(p, &v, int::size);
		case U32:
			uint v = (uint)self.to_int32(val)!;
			mem::copy(p, &v, uint::size);
		case F32:
			float v = (float)(val.is_number() ? val.as_number() : self.to_number(val)!);
			mem::copy(p, &v, float::size);
		case F64:
			double v = val.is_number() ? val.as_number() : self.to_number(val)!;
			mem::copy(p, &v, double::size);
		case VEC2:
			if (!val.is_vec() || val.as_vec().dims != 2)
			{
				@pool() { return self.throw_error(TYPE_ERROR, "Expected vec2, got %s", self.describe(val))~; };
			}
			float[2] raw = { val.as_vec().v[0], val.as_vec().v[1] };
			mem::copy(p, &raw, 8);
		case VEC3:
			if (!val.is_vec() || val.as_vec().dims != 3)
			{
				@pool() { return self.throw_error(TYPE_ERROR, "Expected vec3, got %s", self.describe(val))~; };
			}
			float[3] raw = { val.as_vec().v[0], val.as_vec().v[1], val.as_vec().v[2] };
			mem::copy(p, &raw, 12);
		case VEC4:
			if (!val.is_vec() || val.as_vec().dims != 4)
			{
				@pool() { return self.throw_error(TYPE_ERROR, "Expected vec4, got %s", self.describe(val))~; };
			}
			float[4] raw = { val.as_vec().v[0], val.as_vec().v[1], val.as_vec().v[2], val.as_vec().v[3] };
			mem::copy(p, &raw, 16);
	}
}

// ---- View & Array Property Dispatch Hooks ----

<*
 Read a struct field directly from `v.data`, falling back to `StructView.prototype` for methods and getters.

 @param [&inout] v : "Target StructView"
 @param key : "Canonical property key"

 @return "Field value, prototype property, or UNDEFINED"
 @return? THROWN
*>
fn Value? Vm.struct_view_get(&self, JsStructView* v, Value key)
{
	StructField* f = v.stype.find_field(key);
	if (f)
	{
		if (!v.data) return self.throw_error(TYPE_ERROR, "StructView backing buffer is detached")~;
		return self.struct_read_field(v.data, f);
	}
	return self.get_from(v.object.proto(), key, object_value(v));
}

<*
 Write a struct field directly into `v.data`. Throws TypeError for unknown fields or immutable/detached buffers.

 @param [&inout] v : "Target StructView"
 @param key : "Canonical property key"
 @param val : "Value to store"

 @return? THROWN
*>
fn void? Vm.struct_view_set(&self, JsStructView* v, Value key, Value val)
{
	StructField* f = v.stype.find_field(key);
	if (!f)
	{
		@pool()
		{
			return self.throw_error(TYPE_ERROR, "Struct '%s' has no field '%s'", v.stype.name, self.key_text(key))~;
		};
	}
	if (!v.data) return self.throw_error(TYPE_ERROR, "StructView backing buffer is detached")~;
	if (v.buffer.immutable) return self.throw_error(TYPE_ERROR, "ArrayBuffer is immutable")~;
	return self.struct_write_field(v.data, f, val);
}

<*
 Test whether `key` is a field of `v` or exists on `v`'s prototype chain.

 @param [&in] v : "Target StructView"
 @param key : "Canonical property key"

 @return "True when `key in v` holds"
*>
fn bool Vm.struct_view_has(&self, JsStructView* v, Value key)
{
	if (v.stype.find_field(key)) return true;
	for (JsObject* p = v.object.proto(); p; p = p.proto())
	{
		if (p.find_own(key)) return true;
	}
	return false;
}

<*
 Append all declared field keys of `v` to `out` in declaration order.

 @param [&in] v : "Target StructView"
 @param [&inout] out : "Destination key list"
*>
fn void Vm.struct_view_own_keys(&self, JsStructView* v, List {Value}* out)
{
	JsStructType* st = v.stype;
	for (uint i = 0; i < st.field_count; i++) out.push(st.fields[i].key);
}

<*
 Read element `index` of a StructArray as a dedicated JsStructView, or UNDEFINED if out of range.

 @param [&inout] arr : "Target StructArray"
 @param index : "Zero-based element index"

 @return "A JsStructView bound to element `index`, or UNDEFINED"
 @return? THROWN
*>
fn Value? Vm.struct_array_get(&self, JsStructArray* arr, uint index)
{
	if (index >= arr.length || !arr.data) return UNDEFINED;
	uint off = arr.byte_offset + index * arr.stype.stride;
	return object_value(self.new_struct_view(arr.stype, arr.buffer, off)!);
}

<* Copy matching fields from another StructView or plain JS object into `dst_buf.data + dst_off`. *>
fn void? copy_record_from(Vm* vm, JsStructType* st, JsArrayBuffer* dst_buf, uint dst_off, Value src) @local
{
	if (!dst_buf.data) return vm.throw_error(TYPE_ERROR, "Backing ArrayBuffer is detached")~;
	if (dst_buf.immutable) return vm.throw_error(TYPE_ERROR, "ArrayBuffer is immutable")~;
	if (!src.is_object())
	{
		@pool() { return vm.throw_error(TYPE_ERROR, "Expected an object or StructView, got %s", vm.describe(src))~; };
	}
	if (src.as_object().kind == STRUCT_VIEW)
	{
		JsStructView* sv = (JsStructView*)src.as_object();
		if (!sv.data) return vm.throw_error(TYPE_ERROR, "Source StructView backing buffer is detached")~;
		char* dst = dst_buf.data + dst_off;
		if (sv.stype == st)
		{
			mem::move(dst, sv.data, (sz)st.stride);
			return;
		}
		for (uint i = 0; i < st.field_count; i++)
		{
			StructField* df = &st.fields[i];
			StructField* sf = sv.stype.find_field(df.key);
			if (!sf) continue;
			if (sf.kind == df.kind)
			{
				mem::move(dst + df.offset, sv.data + sf.offset, (sz)df.kind.size);
			}
			else
			{
				Value fv = vm.struct_read_field(sv.data, sf)!;
				vm.struct_write_field(dst, df, fv)!;
			}
		}
		return;
	}
	for (uint i = 0; i < st.field_count; i++)
	{
		StructField* df = &st.fields[i];
		if (!vm.has_property(src, df.key)!) continue;
		Value fv = vm.get(src, df.key)!;
		if (!dst_buf.data) return vm.throw_error(TYPE_ERROR, "Backing ArrayBuffer is detached")~;
		vm.struct_write_field(dst_buf.data + dst_off, df, fv)!;
	}
}

<*
 Copy fields from `val` (a StructView or plain object) into element `index` of a StructArray.

 @param [&inout] arr : "Target StructArray"
 @param index : "Zero-based element index"
 @param val : "Source StructView or object"

 @return? THROWN
*>
fn void? Vm.struct_array_set(&self, JsStructArray* arr, uint index, Value val)
{
	if (!arr.data) return self.throw_error(TYPE_ERROR, "StructArray backing buffer is detached")~;
	if (index >= arr.length) return self.throw_error(RANGE_ERROR, "StructArray index %d out of bounds (length %d)", index, arr.length)~;
	uint dst_off = arr.byte_offset + index * arr.stype.stride;
	return copy_record_from(self, arr.stype, arr.buffer, dst_off, val);
}

// ---- Receiver & Index Validation ----

<* Validate that `v` is a JsStructType receiver. *>
fn JsStructType*? this_struct_type(Vm* vm, Value v, String method) @local
{
	if (v.is_object() && v.as_object().kind == STRUCT_TYPE) return (JsStructType*)v.as_object();
	@pool() { return vm.throw_error(TYPE_ERROR, "StructType.prototype.%s called on incompatible receiver %s", method, vm.describe(v))~; };
}

<* Validate that `v` is a JsStructView receiver. *>
fn JsStructView*? this_struct_view(Vm* vm, Value v, String method) @local
{
	if (v.is_object() && v.as_object().kind == STRUCT_VIEW) return (JsStructView*)v.as_object();
	@pool() { return vm.throw_error(TYPE_ERROR, "StructView.prototype.%s called on incompatible receiver %s", method, vm.describe(v))~; };
}

<* Validate that `v` is a JsStructArray receiver. *>
fn JsStructArray*? this_struct_array(Vm* vm, Value v, String method) @local
{
	if (v.is_object() && v.as_object().kind == STRUCT_ARRAY) return (JsStructArray*)v.as_object();
	@pool() { return vm.throw_error(TYPE_ERROR, "StructArray.prototype.%s called on incompatible receiver %s", method, vm.describe(v))~; };
}

<* Validate a non-negative integer index in `[0, arr.length)` for a StructArray method. *>
fn uint? check_struct_array_index(Vm* vm, JsStructArray* arr, Value v, String method) @inline @local
{
	if (!arr.data) return vm.throw_error(TYPE_ERROR, "StructArray backing buffer is detached")~;
	if (v.is_int())
	{
		int i = v.as_int();
		if (i < 0 || (uint)i >= arr.length)
		{
			return vm.throw_error(RANGE_ERROR, "StructArray.%s index %d out of bounds (length %d)", method, i, arr.length)~;
		}
		return (uint)i;
	}
	double d = vm.to_number(v)!;
	if (d != d || d < 0 || d != math::floor(d) || d >= (double)arr.length)
	{
		@pool() { return vm.throw_error(RANGE_ERROR, "StructArray.%s index %s out of bounds (length %d)", method, vm.describe(v), arr.length)~; };
	}
	return (uint)d;
}

// ---- Struct Namespace & StructType Natives ----

<* `Struct()` constructor guard; scripts must use `Struct.define(name, schema)`. *>
fn Value? native_struct_ctor(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	return vm.throw_error(TYPE_ERROR, "Struct cannot be constructed directly; use Struct.define(name, schema)")~;
}

<* `Struct.define(name, schemaObj)`: define a packed JsStructType from a plain field schema. *>
fn Value? native_struct_define(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	Value name_val = arg(args, 0);
	if (!name_val.is_string())
	{
		@pool() { return vm.throw_error(TYPE_ERROR, "Struct.define requires a string name, got %s", vm.describe(name_val))~; };
	}
	Value schema_val = arg(args, 1);
	if (!schema_val.is_object())
	{
		@pool() { return vm.throw_error(TYPE_ERROR, "Struct.define requires a schema object, got %s", vm.describe(schema_val))~; };
	}
	List {Value} keys;
	keys.init(mem);
	defer keys.free();
	vm.own_keys(schema_val.as_object(), &keys)!;
	@pool()
	{
		String name = name_val.as_string().tutf8();
		sz count = keys.len();
		String[] field_names = count ? mem::temp_array(String, count) : {};
		StructFieldKind[] field_kinds = count ? mem::temp_array(StructFieldKind, count) : {};
		foreach (i, key : keys)
		{
			if (!key.is_string())
			{
				return vm.throw_error(TYPE_ERROR, "Struct '%s' field name cannot be a numeric index '%s'", name, vm.key_text(key))~;
			}
			String fname = key.as_string().tutf8();
			Value spec = vm.get(schema_val, key)!;
			if (!spec.is_string())
			{
				return vm.throw_error(TYPE_ERROR, "Struct '%s' field '%s' type must be a string, got %s", name, fname, vm.describe(spec))~;
			}
			String type_name = spec.as_string().tutf8();
			StructFieldKind? kind = parse_struct_field_kind(type_name);
			if (catch kind)
			{
				return vm.throw_error(TYPE_ERROR, "Unknown field type '%s' for '%s.%s'", type_name, name, fname)~;
			}
			field_names[i] = fname;
			field_kinds[i] = kind;
		}
		JsStructType* st = vm.define_struct_type(name, field_names, field_kinds)!;
		return object_value(st);
	};
}

<* `StructType.prototype.name` getter. *>
fn Value? native_struct_type_name(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructType* st = this_struct_type(vm, this_value, "name")!;
	return vm.str_value(st.name);
}

<* `StructType.prototype.stride` and `.byteLength` getter. *>
fn Value? native_struct_type_stride(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructType* st = this_struct_type(vm, this_value, callee.native_name)!;
	return integer((int)st.stride);
}

<* `StructType.prototype.array(length)`: allocate a contiguous zeroed StructArray backed by one ArrayBuffer. *>
fn Value? native_struct_type_array(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructType* st = this_struct_type(vm, this_value, "array")!;
	Value len_val = arg(args, 0);
	double n = len_val.is_undefined() ? 0 : vm.to_number(len_val)!;
	if (n < 0 || n != n || n == double::inf || n != math::floor(n) || n > (double)uint::max)
	{
		@pool() { return vm.throw_error(RANGE_ERROR, "Invalid StructArray length: %s", vm.describe(len_val))~; };
	}
	uint length = (uint)n;
	ulong total_bytes = (ulong)length * (ulong)st.stride;
	if (total_bytes > MAX_STRUCT_ARRAY_BYTES)
	{
		return vm.throw_error(RANGE_ERROR, "StructArray byte length %d exceeds maximum", total_bytes)~;
	}
	JsArrayBuffer* buf = vm.new_buffer((usz)total_bytes)!;
	return object_value(vm.new_struct_array(st, buf, 0, length)!);
}

<* `StructType.prototype.create(init?)`: allocate a standalone 1-record StructView, optionally initialized from `init`. *>
fn Value? native_struct_type_create(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructType* st = this_struct_type(vm, this_value, "create")!;
	JsArrayBuffer* buf = vm.new_buffer(st.stride)!;
	JsStructView* view = vm.new_struct_view(st, buf, 0)!;
	Value init = arg(args, 0);
	if (!init.is_undefined())
	{
		vm.roots.push(object_value(view));
		defer (void)vm.roots.pop();
		copy_record_from(vm, st, buf, 0, init)!;
	}
	return object_value(view);
}

<* `StructType.prototype.fromBuffer(arrayBuffer, byteOffset?, length?)`: zero-copy StructArray over an ArrayBuffer. *>
fn Value? native_struct_type_from_buffer(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructType* st = this_struct_type(vm, this_value, "fromBuffer")!;
	Value buf_val = arg(args, 0);
	if (!buf_val.is_object() || buf_val.as_object().kind != ARRAY_BUFFER)
	{
		@pool() { return vm.throw_error(TYPE_ERROR, "StructType.fromBuffer requires an ArrayBuffer, got %s", vm.describe(buf_val))~; };
	}
	JsArrayBuffer* buf = (JsArrayBuffer*)buf_val.as_object();
	ulong off = 0;
	if (!arg(args, 1).is_undefined())
	{
		double d = vm.to_number(args[1])!;
		if (d != d || d < 0 || d != math::floor(d) || d > (double)buf.byte_length || d > (double)uint::max)
		{
			@pool() { return vm.throw_error(RANGE_ERROR, "Start offset %s is outside the bounds of the buffer", vm.describe(args[1]))~; };
		}
		off = (ulong)d;
	}
	ulong rem = (ulong)buf.byte_length - off;
	ulong len;
	if (arg(args, 2).is_undefined())
	{
		if (rem % st.stride != 0)
		{
			return vm.throw_error(RANGE_ERROR, "Byte length %d of %s StructArray must be a multiple of stride %d", rem, st.name, st.stride)~;
		}
		len = rem / st.stride;
		if (len > uint::max) return vm.throw_error(RANGE_ERROR, "StructArray length exceeds maximum")~;
	}
	else
	{
		double d = vm.to_number(args[2])!;
		if (d != d || d < 0 || d != math::floor(d) || d > (double)uint::max)
		{
			@pool() { return vm.throw_error(RANGE_ERROR, "Invalid StructArray length: %s", vm.describe(args[2]))~; };
		}
		len = (ulong)d;
		if (len * (ulong)st.stride > rem)
		{
			return vm.throw_error(RANGE_ERROR, "StructArray length %d exceeds ArrayBuffer bounds", len)~;
		}
	}
	return object_value(vm.new_struct_array(st, buf, (uint)off, (uint)len)!);
}

<* `StructType.prototype.offsetOf(fieldName)`: return byte offset of `fieldName`, or `-1` if missing. *>
fn Value? native_struct_type_offset_of(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructType* st = this_struct_type(vm, this_value, "offsetOf")!;
	Value arg0 = arg(args, 0);
	if (arg0.is_undefined()) return integer(-1);
	Value key = vm.to_key(arg0)!;
	StructField* f = st.find_field(key);
	return f ? integer((int)f.offset) : integer(-1);
}

// ---- StructView Natives ----

<* `StructView.prototype.copyFrom(otherOrObj)`: copy matching fields into this view. *>
fn Value? native_struct_view_copy_from(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructView* view = this_struct_view(vm, this_value, "copyFrom")!;
	if (!view.data) return vm.throw_error(TYPE_ERROR, "StructView backing buffer is detached")~;
	copy_record_from(vm, view.stype, view.buffer, view.byte_offset, arg(args, 0))!;
	return this_value;
}

<* `StructView.prototype.zero()`: zero all `stride` bytes of this record in place. *>
fn Value? native_struct_view_zero(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructView* view = this_struct_view(vm, this_value, "zero")!;
	if (!view.data) return vm.throw_error(TYPE_ERROR, "StructView backing buffer is detached")~;
	if (view.buffer.immutable) return vm.throw_error(TYPE_ERROR, "ArrayBuffer is immutable")~;
	mem::clear(view.data, (sz)view.stype.stride);
	return this_value;
}

<* `StructView.prototype.toObject()`: materialize all fields as a plain JS object. *>
fn Value? native_struct_view_to_object(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructView* view = this_struct_view(vm, this_value, "toObject")!;
	if (!view.data) return vm.throw_error(TYPE_ERROR, "StructView backing buffer is detached")~;
	JsObject* out = vm.heap.new_object(vm.object_proto) ?? vm.oom()~!;
	JsStructType* st = view.stype;
	for (uint i = 0; i < st.field_count; i++)
	{
		StructField* f = &st.fields[i];
		Value val = vm.struct_read_field(view.data, f)!;
		out.add(&vm.heap, f.key, val) ?? vm.oom()~!;
	}
	return object_value(out);
}

<* `StructView.prototype.byteOffset` getter. *>
fn Value? native_struct_view_byte_offset(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructView* view = this_struct_view(vm, this_value, "byteOffset")!;
	return number((double)view.byte_offset);
}

<* `StructView.prototype.buffer` getter. *>
fn Value? native_struct_view_buffer(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructView* view = this_struct_view(vm, this_value, "buffer")!;
	return object_value(view.buffer);
}

// ---- StructArray Natives ----

<* `StructArray.prototype.length` getter. *>
fn Value? native_struct_array_length(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	return number((double)this_struct_array(vm, this_value, "length")!.length);
}

<* `StructArray.prototype.stride` getter. *>
fn Value? native_struct_array_stride(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	return integer((int)this_struct_array(vm, this_value, "stride")!.stype.stride);
}

<* `StructArray.prototype.byteLength` getter. *>
fn Value? native_struct_array_byte_length(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "byteLength")!;
	return number((double)((ulong)arr.length * (ulong)arr.stype.stride));
}

<* `StructArray.prototype.byteOffset` getter. *>
fn Value? native_struct_array_byte_offset(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	return number((double)this_struct_array(vm, this_value, "byteOffset")!.byte_offset);
}

<* `StructArray.prototype.buffer` getter. *>
fn Value? native_struct_array_buffer(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	return object_value(this_struct_array(vm, this_value, "buffer")!.buffer);
}

<* `StructArray.prototype.bytes` getter: zero-copy Uint8Array view over `[byteOffset, byteOffset + byteLength)`. *>
fn Value? native_struct_array_bytes(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "bytes")!;
	ulong byte_len = arr.data ? (ulong)arr.length * (ulong)arr.stype.stride : 0;
	uint off = arr.data ? arr.byte_offset : 0;
	return object_value(vm.new_typed(UINT8, arr.buffer, off, (uint)byte_len)!);
}

<* `StructArray.prototype.at(i)`: rebind and return the pooled cursor view (zero-alloc), or undefined if out of range. *>
fn Value? native_struct_array_at(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "at")!;
	Value idx_val = arg(args, 0);
	uint idx;
	if (idx_val.is_int())
	{
		int i = idx_val.as_int();
		if (i < 0 || (uint)i >= arr.length) return UNDEFINED;
		idx = (uint)i;
	}
	else
	{
		double d = vm.to_number(idx_val)!;
		if (d != d || d < 0 || d != math::floor(d) || d >= (double)arr.length) return UNDEFINED;
		idx = (uint)d;
	}
	if (!arr.data) return UNDEFINED;
	return object_value(vm.struct_array_cursor(arr, idx)!);
}

<* `StructArray.prototype.get(i, field)`: read one field directly with zero view allocation. *>
fn Value? native_struct_array_get(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "get")!;
	uint idx = check_struct_array_index(vm, arr, arg(args, 0), "get")!;
	Value key = vm.to_key(arg(args, 1))!;
	StructField* f = arr.stype.find_field(key);
	if (!f)
	{
		@pool() { return vm.throw_error(TYPE_ERROR, "Struct '%s' has no field '%s'", arr.stype.name, vm.key_text(key))~; };
	}
	return vm.struct_read_field(arr.data + (usz)idx * arr.stype.stride, f);
}

<* `StructArray.prototype.set(i, field, val)`: write one field directly with zero view allocation. *>
fn Value? native_struct_array_set(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "set")!;
	if (arr.buffer.immutable) return vm.throw_error(TYPE_ERROR, "ArrayBuffer is immutable")~;
	uint idx = check_struct_array_index(vm, arr, arg(args, 0), "set")!;
	Value key = vm.to_key(arg(args, 1))!;
	StructField* f = arr.stype.find_field(key);
	if (!f)
	{
		@pool() { return vm.throw_error(TYPE_ERROR, "Struct '%s' has no field '%s'", arr.stype.name, vm.key_text(key))~; };
	}
	vm.struct_write_field(arr.data + (usz)idx * arr.stype.stride, f, arg(args, 2))!;
	return this_value;
}

<* `StructArray.prototype.copy(dstIndex, srcIndex)`: copy one packed record (`stride` bytes) directly. *>
fn Value? native_struct_array_copy(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "copy")!;
	if (arr.buffer.immutable) return vm.throw_error(TYPE_ERROR, "ArrayBuffer is immutable")~;
	uint dst = check_struct_array_index(vm, arr, arg(args, 0), "copy")!;
	uint src = check_struct_array_index(vm, arr, arg(args, 1), "copy")!;
	if (dst != src)
	{
		usz stride = arr.stype.stride;
		mem::copy(arr.data + (usz)dst * stride, arr.data + (usz)src * stride, (sz)stride);
	}
	return this_value;
}

<* `StructArray.prototype.swap(i, j)`: swap two packed records in place (`stride` bytes) with zero heap allocation. *>
fn Value? native_struct_array_swap(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "swap")!;
	if (arr.buffer.immutable) return vm.throw_error(TYPE_ERROR, "ArrayBuffer is immutable")~;
	uint i = check_struct_array_index(vm, arr, arg(args, 0), "swap")!;
	uint j = check_struct_array_index(vm, arr, arg(args, 1), "swap")!;
	if (i != j)
	{
		sz stride = (sz)arr.stype.stride;
		char* a = arr.data + (usz)i * (usz)stride;
		char* b = arr.data + (usz)j * (usz)stride;
		char[256] tmp;
		sz off = 0;
		while (off < stride)
		{
			sz chunk = min(stride - off, tmp.len);
			mem::copy(&tmp, a + off, chunk);
			mem::copy(a + off, b + off, chunk);
			mem::copy(b + off, &tmp, chunk);
			off += chunk;
		}
	}
	return this_value;
}

<* `StructArray.prototype.zero(i?)`: zero one packed record at `i` or the entire array when omitted. *>
fn Value? native_struct_array_zero(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "zero")!;
	if (arr.buffer.immutable) return vm.throw_error(TYPE_ERROR, "ArrayBuffer is immutable")~;
	if (args.len == 0 || args[0].is_undefined())
	{
		if (arr.length > 0)
		{
			if (!arr.data) return vm.throw_error(TYPE_ERROR, "StructArray backing buffer is detached")~;
			mem::clear(arr.data, (sz)((usz)arr.length * arr.stype.stride));
		}
		return this_value;
	}
	uint idx = check_struct_array_index(vm, arr, args[0], "zero")!;
	mem::clear(arr.data + (usz)idx * arr.stype.stride, (sz)arr.stype.stride);
	return this_value;
}

<* `StructArray.prototype.forEach(fn, thisArg?)`: iterate `0..length-1` reusing the single pooled cursor. *>
fn Value? native_struct_array_for_each(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsStructArray* arr = this_struct_array(vm, this_value, "forEach")!;
	Value fun = vm.callback(args, "forEach")!;
	Value this_arg = arg(args, 1);
	if (arr.length == 0) return UNDEFINED;
	if (!arr.data) return vm.throw_error(TYPE_ERROR, "StructArray backing buffer is detached")~;
	JsStructView* c = vm.struct_array_cursor(arr, 0)!;
	Value cval = object_value(c);
	uint stride = arr.stype.stride;
	for (uint i = 0; i < arr.length; i++)
	{
		c.byte_offset = arr.byte_offset + i * stride;
		c.data = arr.data ? arr.data + (usz)i * stride : null;
		Value[3] call_args = { cval, integer((int)i), this_value };
		(void)vm.call(fun, this_arg, &call_args)!;
	}
	return UNDEFINED;
}

<* `StructArray.prototype[Symbol.iterator]()`: return an iterator yielding each `pool[i]` StructView. *>
fn Value? native_struct_array_iterator(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	(void)this_struct_array(vm, this_value, "[Symbol.iterator]")!;
	return vm.new_iterator(this_value, ARRAY_VALUES);
}

// ---- Registration ----

<*
 Register the global Struct namespace and prototypes for StructType, StructView, and StructArray.

 @return? OUT_OF_MEMORY
*>
fn void? Vm.init_struct_pool(&self)
{
	Heap* h = &self.heap;

	self.struct_type_proto = h.new_object(self.object_proto)!;
	JsObject* tp = self.struct_type_proto;
	JsFunction* struct_ctor = self.define_constructor("Struct", &native_struct_ctor, 0, tp)!;
	self.define_native(struct_ctor, "define", &native_struct_define, 2)!;
	self.define_getter(tp, "name", &native_struct_type_name)!;
	self.define_getter(tp, "stride", &native_struct_type_stride)!;
	self.define_getter(tp, "byteLength", &native_struct_type_stride)!;
	self.define_native(tp, "array", &native_struct_type_array, 1)!;
	self.define_native(tp, "create", &native_struct_type_create, 1)!;
	self.define_native(tp, "fromBuffer", &native_struct_type_from_buffer, 3)!;
	self.define_native(tp, "offsetOf", &native_struct_type_offset_of, 1)!;

	self.struct_view_proto = h.new_object(self.object_proto)!;
	JsObject* vp = self.struct_view_proto;
	self.define_native(vp, "copyFrom", &native_struct_view_copy_from, 1)!;
	self.define_native(vp, "zero", &native_struct_view_zero, 0)!;
	self.define_native(vp, "toObject", &native_struct_view_to_object, 0)!;
	self.define_getter(vp, "byteOffset", &native_struct_view_byte_offset)!;
	self.define_getter(vp, "buffer", &native_struct_view_buffer)!;

	self.struct_array_proto = h.new_object(self.object_proto)!;
	JsObject* ap = self.struct_array_proto;
	self.define_getter(ap, "length", &native_struct_array_length)!;
	self.define_getter(ap, "stride", &native_struct_array_stride)!;
	self.define_getter(ap, "byteLength", &native_struct_array_byte_length)!;
	self.define_getter(ap, "byteOffset", &native_struct_array_byte_offset)!;
	self.define_getter(ap, "buffer", &native_struct_array_buffer)!;
	self.define_getter(ap, "bytes", &native_struct_array_bytes)!;
	self.define_native(ap, "at", &native_struct_array_at, 1)!;
	self.define_native(ap, "get", &native_struct_array_get, 2)!;
	self.define_native(ap, "set", &native_struct_array_set, 3)!;
	self.define_native(ap, "copy", &native_struct_array_copy, 2)!;
	self.define_native(ap, "swap", &native_struct_array_swap, 2)!;
	self.define_native(ap, "zero", &native_struct_array_zero, 1)!;
	self.define_native(ap, "forEach", &native_struct_array_for_each, 1)!;
	JsFunction* iter = self.new_native("[Symbol.iterator]", &native_struct_array_iterator, 0)!;
	ap.add(h, self.sym_iterator, object_value(iter), METHOD_PROP)!;
}
