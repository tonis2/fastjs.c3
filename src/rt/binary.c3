module fastjs::rt;
import std::math, std::core::dstring;

<* Default initial byte capacity for BinaryWriter when none is given. *>
const uint DEFAULT_WRITER_CAP = 64;

<* Maximum byte capacity for BinaryWriter, bounded so signed sz arithmetic never overflows. *>
const uint MAX_WRITER_CAP = 0x7FFF_FFFF;

<* Protobuf wire types recognized by BinaryReader.skip. *>
constset WireType : int
{
	VARINT = 0,
	FIXED64 = 1,
	LEN = 2,
	FIXED32 = 5,
}

<* Mutable byte buffer for binary and protobuf encoding. *>
struct JsBinaryWriter
{
	inline JsObject object;
	<* Owned byte buffer, null when cap is 0; freed in finalize(). *>
	char* data;
	<* Current write cursor in bytes. *>
	uint pos;
	<* Allocated capacity of data in bytes. *>
	uint cap;
}

<* Bounds-checked cursor over a JsArrayBuffer slice for binary and protobuf decoding. *>
struct JsBinaryReader
{
	inline JsObject object;
	<* Backing ArrayBuffer kept rooted by GC tracing. *>
	JsArrayBuffer* buffer;
	<* Borrowed pointer into buffer.data at this reader's base offset; null when empty. *>
	char* data;
	<* Current read cursor in bytes relative to data. *>
	uint pos;
	<* Exclusive upper bound of readable bytes relative to data. *>
	uint end;
}

<* Extracted view of an ArrayBuffer, TypedArray, or DataView byte range. *>
struct ByteSlice @local
{
	<* Backing ArrayBuffer. *>
	JsArrayBuffer* buffer;
	<* Borrowed pointer to the first byte; null when len is 0. *>
	char* data;
	<* Byte length of the slice. *>
	uint len;
}

<*
 Release external memory owned by this writer. Called by GC finalization.
*>
fn void JsBinaryWriter.finalize(&self)
{
	free(self.data);
	self.data = null;
	self.pos = 0;
	self.cap = 0;
}

<*
 External bytes owned by this writer outside its GC block, matching `account`.

 @return "Allocated buffer size in bytes"
*>
fn usz JsBinaryWriter.extra_size(&self) => self.data ? (usz)self.cap : 0;

<*
 Convert a JS double to 64-bit two's complement bits without out-of-range float-to-int casts.

 @param d : "Source JS number"

 @return "Unsigned 64-bit representation"
*>
fn ulong double_to_u64(double d) @local
{
	if (d != d || d == double::inf || d == -double::inf) return 0;
	d = math::trunc(d);
	if (d >= 0.0)
	{
		if (d < 18446744073709551616.0) return (ulong)d;
		double m = d % 18446744073709551616.0;
		return m >= 0.0 && m < 18446744073709551616.0 ? (ulong)m : 0;
	}
	if (d >= -9223372036854775808.0) return (ulong)(long)d;
	double m = d % 18446744073709551616.0;
	if (m < 0.0) m += 18446744073709551616.0;
	return m >= 0.0 && m < 18446744073709551616.0 ? (ulong)m : 0;
}

<*
 Write a 32-bit unsigned integer in little-endian byte order.

 @param [&out] dst : "Destination pointer with at least 4 writable bytes"
 @param v : "Value to encode"
*>
fn void write_le32(char* dst, uint v) @inline @local
{
	dst[0] = (char)v;
	dst[1] = (char)(v >> 8);
	dst[2] = (char)(v >> 16);
	dst[3] = (char)(v >> 24);
}

<*
 Write a 64-bit unsigned integer in little-endian byte order.

 @param [&out] dst : "Destination pointer with at least 8 writable bytes"
 @param v : "Value to encode"
*>
fn void write_le64(char* dst, ulong v) @inline @local
{
	dst[0] = (char)v;
	dst[1] = (char)(v >> 8);
	dst[2] = (char)(v >> 16);
	dst[3] = (char)(v >> 24);
	dst[4] = (char)(v >> 32);
	dst[5] = (char)(v >> 40);
	dst[6] = (char)(v >> 48);
	dst[7] = (char)(v >> 56);
}

<*
 Read a 32-bit unsigned integer in little-endian byte order.

 @param [&in] src : "Source pointer with at least 4 readable bytes"

 @return "Decoded uint32"
*>
fn uint read_le32(char* src) @inline @local
{
	return (uint)src[0] | ((uint)src[1] << 8) | ((uint)src[2] << 16) | ((uint)src[3] << 24);
}

<*
 Read a 64-bit unsigned integer in little-endian byte order.

 @param [&in] src : "Source pointer with at least 8 readable bytes"

 @return "Decoded uint64"
*>
fn ulong read_le64(char* src) @inline @local
{
	return (ulong)src[0] | ((ulong)src[1] << 8) | ((ulong)src[2] << 16) | ((ulong)src[3] << 24)
		| ((ulong)src[4] << 32) | ((ulong)src[5] << 40) | ((ulong)src[6] << 48) | ((ulong)src[7] << 56);
}

<*
 Convert a JS value to 64-bit unsigned bits, handling negative numbers as two's complement.

 @param v : "JS value to convert"

 @return "64-bit unsigned bit pattern"
 @return? THROWN
*>
fn ulong? Vm.to_uint64(&self, Value v) @inline
{
	if (v.is_int()) return (ulong)(long)v.as_int();
	return double_to_u64(self.to_number(v)!);
}

<*
 Validate that a receiver is a BinaryWriter.

 @param v : "Receiver value"
 @param [in] method : "Method name for error reporting"

 @return "The receiver as JsBinaryWriter*"
 @return? THROWN
*>
fn JsBinaryWriter*? Vm.this_writer(&self, Value v, String method)
{
	if (v.is_object() && v.as_object().kind == BINARY_WRITER) return (JsBinaryWriter*)v.as_object();
	return self.throw_error(TYPE_ERROR, "BinaryWriter.prototype.%s called on incompatible receiver %s", method, self.describe(v))~;
}

<*
 Validate that a receiver is a BinaryReader.

 @param v : "Receiver value"
 @param [in] method : "Method name for error reporting"

 @return "The receiver as JsBinaryReader*"
 @return? THROWN
*>
fn JsBinaryReader*? Vm.this_reader(&self, Value v, String method)
{
	if (v.is_object() && v.as_object().kind == BINARY_READER) return (JsBinaryReader*)v.as_object();
	return self.throw_error(TYPE_ERROR, "BinaryReader.prototype.%s called on incompatible receiver %s", method, self.describe(v))~;
}

<*
 Resize a writer's backing buffer to `next_cap`, zeroing new bytes and accounting to the GC.

 @param [&inout] w : "Writer to grow"
 @param next_cap : "New capacity in bytes"
 @require next_cap > w.cap : "Target capacity must exceed current capacity"
 @require next_cap <= MAX_WRITER_CAP : "Capacity exceeds maximum"

 @return? THROWN
*>
fn void? Vm.writer_realloc(&self, JsBinaryWriter* w, uint next_cap)
{
	usz delta = (usz)(next_cap - w.cap);
	if (usz limit = self.heap.limit)
	{
		self.heap.take_growth();
		if (self.heap.bytes + delta > limit && @catch(self.heap.make_room(delta)))
		{
			return self.throw_error(RANGE_ERROR, "BinaryWriter allocation failed")~;
		}
	}
	char* next = (char*)mem::calloc((sz)next_cap);
	if (w.data)
	{
		if (w.pos) mem::copy(next, w.data, (sz)w.pos);
		free(w.data);
	}
	account((sz)delta);
	w.data = next;
	w.cap = next_cap;
}

<*
 Ensure a writer has room for `need` additional bytes past `w.pos`.

 @param [&inout] w : "Writer to reserve space in"
 @param need : "Additional bytes required"

 @return? THROWN
*>
fn void? Vm.writer_ensure(&self, JsBinaryWriter* w, uint need)
{
	if (need <= w.cap - w.pos) return;
	ulong required = (ulong)w.pos + (ulong)need;
	if (required > MAX_WRITER_CAP) return self.throw_error(RANGE_ERROR, "BinaryWriter buffer overflow")~;
	ulong cap = w.cap ? (ulong)w.cap * 2 : DEFAULT_WRITER_CAP;
	while (cap < required) cap *= 2;
	if (cap > MAX_WRITER_CAP) cap = MAX_WRITER_CAP;
	self.writer_realloc(w, (uint)cap)!;
}

<*
 Write an unsigned 32-bit LEB128 varint into a writer.

 @param [&inout] w : "Target writer"
 @param v : "Unsigned 32-bit value to encode"

 @return? THROWN
*>
fn void? Vm.writer_varint32(&self, JsBinaryWriter* w, uint v)
{
	self.writer_ensure(w, 5)!;
	char* dst = w.data + w.pos;
	uint n = 0;
	while (v >= 0x80)
	{
		dst[n++] = (char)((v & 0x7F) | 0x80);
		v >>= 7;
	}
	dst[n++] = (char)v;
	w.pos += n;
}

<*
 Write a 64-bit LEB128 varint into a writer.

 @param [&inout] w : "Target writer"
 @param v : "64-bit bit pattern to encode"

 @return? THROWN
*>
fn void? Vm.writer_varint64(&self, JsBinaryWriter* w, ulong v)
{
	self.writer_ensure(w, 10)!;
	char* dst = w.data + w.pos;
	uint n = 0;
	while (v >= 0x80)
	{
		dst[n++] = (char)((v & 0x7F) | 0x80);
		v >>= 7;
	}
	dst[n++] = (char)v;
	w.pos += n;
}

<*
 Append `len` raw bytes to a writer, optionally prefixed by their uint32 varint length.

 @param [&inout] w : "Target writer"
 @param [in] src : "Source bytes, may be null when len is 0"
 @param len : "Number of bytes to append"
 @param prefixed : "Write a varint32 length prefix before the payload"
 @require len == 0 || src != null : "Null source with non-zero length"

 @return? THROWN
*>
fn void? Vm.writer_append_bytes(&self, JsBinaryWriter* w, char* src, uint len, bool prefixed)
{
	if (prefixed)
	{
		if ((ulong)len + 5 > MAX_WRITER_CAP) return self.throw_error(RANGE_ERROR, "BinaryWriter buffer overflow")~;
		self.writer_ensure(w, len + 5)!;
		self.writer_varint32(w, len)!;
	}
	else
	{
		self.writer_ensure(w, len)!;
	}
	if (len)
	{
		mem::copy(w.data + w.pos, src, (sz)len);
		w.pos += len;
	}
}

<*
 Extract a bounds-checked byte view from a TypedArray, DataView, or ArrayBuffer.

 @param src : "Source TypedArray, DataView, or ArrayBuffer"
 @param offset_arg : "Optional byte offset, or UNDEFINED for 0"
 @param length_arg : "Optional byte length, or UNDEFINED for the remainder"

 @return "Validated ByteSlice pointing into src's buffer"
 @return? THROWN
*>
fn ByteSlice? Vm.extract_bytes(&self, Value src, Value offset_arg, Value length_arg)
{
	if (!src.is_object()) return self.throw_error(TYPE_ERROR, "Expected a TypedArray, DataView, or ArrayBuffer")~;
	JsObject* o = src.as_object();
	JsArrayBuffer* buffer;
	char* base_data;
	usz base_len;
	switch (o.kind)
	{
		case ARRAY_BUFFER:
			buffer = (JsArrayBuffer*)o;
			base_data = buffer.data;
			base_len = buffer.byte_length;
		case TYPED_ARRAY:
		case DATA_VIEW:
			JsTypedArray* t = (JsTypedArray*)o;
			buffer = t.buffer;
			base_data = t.data;
			base_len = (usz)t.length * t.tkind.size;
		default:
			return self.throw_error(TYPE_ERROR, "Expected a TypedArray, DataView, or ArrayBuffer")~;
	}
	usz off = 0;
	if (!offset_arg.is_undefined())
	{
		double d = self.to_number(offset_arg)!;
		if (d != d || d < 0 || d != math::floor(d) || d > (double)base_len)
		{
			return self.throw_error(RANGE_ERROR, "Byte offset is outside the bounds of the buffer")~;
		}
		off = (usz)d;
	}
	usz avail = base_len - off;
	usz len;
	if (length_arg.is_undefined())
	{
		len = avail;
	}
	else
	{
		double d = self.to_number(length_arg)!;
		if (d != d || d < 0 || d != math::floor(d) || d > (double)avail)
		{
			return self.throw_error(RANGE_ERROR, "Byte length is outside the bounds of the buffer")~;
		}
		len = (usz)d;
	}
	if (len > uint::max) return self.throw_error(RANGE_ERROR, "Byte length exceeds maximum")~;
	char* data = len > 0 && base_data != null ? base_data + off : null;
	return (ByteSlice){ .buffer = buffer, .data = data, .len = (uint)len };
}

<*
 Consume `n` bytes from a reader and return a pointer to the start of the consumed slice.

 @param [&inout] r : "Reader to advance"
 @param n : "Number of bytes to consume"
 @require n > 0 : "Read length must be positive"

 @return "Borrowed pointer to the n consumed bytes"
 @return? THROWN
*>
fn char*? Vm.reader_take(&self, JsBinaryReader* r, uint n) @inline
{
	if (n > r.end - r.pos) return self.throw_error(RANGE_ERROR, "Unexpected end of BinaryReader")~;
	char* p = r.data + r.pos;
	r.pos += n;
	return p;
}

<*
 Decode a 64-bit LEB128 varint (up to 10 bytes) from a reader.

 @param [&inout] r : "Reader to advance on success"

 @return "Decoded 64-bit unsigned value"
 @return? THROWN
*>
fn ulong? Vm.reader_varint64(&self, JsBinaryReader* r)
{
	if (r.pos >= r.end) return self.throw_error(RANGE_ERROR, "Unexpected end of BinaryReader")~;
	char b0 = r.data[r.pos];
	if (b0 < 0x80)
	{
		r.pos++;
		return (ulong)b0;
	}
	ulong result = 0;
	uint shift = 0;
	uint p = r.pos;
	for (uint i = 0; i < 10; i++)
	{
		if (p >= r.end) return self.throw_error(RANGE_ERROR, "Unexpected end of BinaryReader")~;
		char b = r.data[p++];
		if (i == 9)
		{
			// Byte 10 carries only bit 63 and must have its continuation bit clear.
			if (b > 1) return self.throw_error(RANGE_ERROR, "Malformed varint")~;
			result |= (ulong)b << 63;
			r.pos = p;
			return result;
		}
		result |= (ulong)(b & 0x7F) << shift;
		if (b < 0x80)
		{
			r.pos = p;
			return result;
		}
		shift += 7;
	}
	return self.throw_error(RANGE_ERROR, "Malformed varint")~;
}

<*
 Decode a 32-bit varint with a 1-byte fast path, accepting up to 10-byte protobuf varints.

 @param [&inout] r : "Reader to advance on success"

 @return "Low 32 bits of the decoded varint"
 @return? THROWN
*>
fn uint? Vm.reader_varint32(&self, JsBinaryReader* r) @inline
{
	if (r.pos >= r.end) return self.throw_error(RANGE_ERROR, "Unexpected end of BinaryReader")~;
	char b0 = r.data[r.pos];
	if (b0 < 0x80)
	{
		r.pos++;
		return (uint)b0;
	}
	return (uint)self.reader_varint64(r)!;
}

<*
 Read a varint32 byte length and verify that many bytes remain, restoring `r.pos` on truncation.

 @param [&inout] r : "Reader to advance past the length prefix"

 @return "Validated payload length in bytes"
 @return? THROWN
*>
fn uint? Vm.reader_len_prefix(&self, JsBinaryReader* r) @inline
{
	uint saved_pos = r.pos;
	uint len = self.reader_varint32(r)!;
	if (len > r.end - r.pos)
	{
		r.pos = saved_pos;
		return self.throw_error(RANGE_ERROR, "Unexpected end of BinaryReader")~;
	}
	return len;
}

<*
 Validate an explicit byte-length argument against the reader's remaining bytes.

 @param [&in] r : "Reader providing the remaining-byte bound"
 @param len_arg : "JS length argument"
 @param [in] method : "Method name for error reporting"

 @return "Validated byte length"
 @return? THROWN
*>
fn uint? Vm.reader_arg_len(&self, JsBinaryReader* r, Value len_arg, String method) @inline
{
	double d = self.to_number(len_arg)!;
	if (d != d || d < 0 || d != math::floor(d) || d > (double)(r.end - r.pos))
	{
		return self.throw_error(RANGE_ERROR, "BinaryReader %s length out of bounds", method)~;
	}
	return (uint)d;
}

<*
 Allocate a new Uint8Array holding a copy of `len` bytes from `src`.

 @param [in] src : "Source bytes, may be null when len is 0"
 @param len : "Byte length to copy"
 @require len == 0 || src != null : "Null source with non-zero length"

 @return "The newly allocated Uint8Array as a JS value"
 @return? THROWN
*>
fn Value? Vm.new_uint8_copy(&self, char* src, uint len)
{
	JsArrayBuffer* buf = self.new_buffer(len)!;
	if (len) mem::copy(buf.data, src, (sz)len);
	return object_value(self.new_typed(UINT8, buf, 0, len)!);
}

<*
 Decode a UTF-8 byte slice into a JsString, returning the cached empty atom when `len` is 0.

 @param [in] src : "UTF-8 source bytes, may be null when len is 0"
 @param len : "Byte length to decode"
 @require len == 0 || src != null : "Null source with non-zero length"

 @return "Decoded JS string value"
 @return? THROWN
*>
fn Value? Vm.decode_utf8_bytes(&self, char* src, uint len)
{
	if (len == 0) return self.atoms.empty;
	JsString*? s = self.heap.string_from_utf8((String)src[:len]);
	if (catch err = s)
	{
		if (err == STRING_TOO_LONG) return self.throw_error(RANGE_ERROR, "Invalid string length")~;
		return self.oom()~;
	}
	return string_value(s);
}

<*
 Define an accessor property with both a native getter and a native setter.

 @param [&inout] obj : "Target prototype or object"
 @param [in] name : "Property name"
 @param getter : "Native getter function"
 @param setter : "Native setter function"

 @return? OUT_OF_MEMORY
*>
fn void? Vm.define_getter_setter(&self, JsObject* obj, String name, NativeFn getter, NativeFn setter)
{
	String gname = string::format(mem, "get %s", name);
	self.owned_names.push(gname);
	String sname = string::format(mem, "set %s", name);
	self.owned_names.push(sname);
	JsFunction* g = self.new_native(gname, getter, 0)!;
	JsFunction* s = self.new_native(sname, setter, 1)!;
	self.define_accessor(obj, self.atom_value(name)!, object_value(g), object_value(s), METHOD_PROP) ?? OUT_OF_MEMORY~!;
}

// ---- BinaryWriter natives ----

<* `new BinaryWriter(cap = 64)` constructor. *>
fn Value? native_binary_writer(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	if (this_value != EMPTY) return vm.throw_error(TYPE_ERROR, "Constructor BinaryWriter requires 'new'")~;
	uint cap = DEFAULT_WRITER_CAP;
	if (!arg(args, 0).is_undefined())
	{
		double d = vm.to_number(args[0])!;
		if (d != d || d < 0 || d > (double)MAX_WRITER_CAP)
		{
			return vm.throw_error(RANGE_ERROR, "Invalid BinaryWriter capacity")~;
		}
		cap = (uint)d;
	}
	JsBinaryWriter* w = (JsBinaryWriter*)vm.heap.new_object(vm.binary_writer_proto, BINARY_WRITER, JsBinaryWriter::size) ?? vm.oom()~!;
	if (cap > 0) vm.writer_realloc(w, cap)!;
	return object_value(w);
}

<* `BinaryWriter.prototype.length` / `pos` getter. *>
fn Value? native_writer_pos(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, callee.native_name)!;
	return number((double)w.pos);
}

<* `BinaryWriter.prototype.u8(b)`: append one unsigned byte. *>
fn Value? native_writer_u8(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "u8")!;
	int v = vm.to_int32(arg(args, 0))!;
	vm.writer_ensure(w, 1)!;
	w.data[w.pos++] = (char)(v & 0xFF);
	return this_value;
}

<* `BinaryWriter.prototype.varint32(v)`: append a 32-bit LEB128 varint. *>
fn Value? native_writer_varint32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "varint32")!;
	uint v = (uint)vm.to_int32(arg(args, 0))!;
	vm.writer_varint32(w, v)!;
	return this_value;
}

<* `BinaryWriter.prototype.varint64(v)`: append a 64-bit LEB128 varint. *>
fn Value? native_writer_varint64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "varint64")!;
	ulong v = vm.to_uint64(arg(args, 0))!;
	vm.writer_varint64(w, v)!;
	return this_value;
}

<* `BinaryWriter.prototype.zigzag32(v)`: append a zigzag-encoded signed 32-bit varint. *>
fn Value? native_writer_zigzag32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "zigzag32")!;
	int i = vm.to_int32(arg(args, 0))!;
	uint z = ((uint)i << 1) ^ (i < 0 ? 0xFFFF_FFFFu : 0u);
	vm.writer_varint32(w, z)!;
	return this_value;
}

<* `BinaryWriter.prototype.zigzag64(v)`: append a zigzag-encoded signed 64-bit varint. *>
fn Value? native_writer_zigzag64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "zigzag64")!;
	long i = (long)vm.to_uint64(arg(args, 0))!;
	ulong z = ((ulong)i << 1) ^ (i < 0 ? 0xFFFF_FFFF_FFFF_FFFFUL : 0UL);
	vm.writer_varint64(w, z)!;
	return this_value;
}

<* `BinaryWriter.prototype.tag(field, wire)`: append a protobuf field tag varint. *>
fn Value? native_writer_tag(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "tag")!;
	uint field = (uint)vm.to_int32(arg(args, 0))!;
	uint wire = (uint)vm.to_int32(arg(args, 1))!;
	vm.writer_varint32(w, (field << 3) | (wire & 7))!;
	return this_value;
}

<* `BinaryWriter.prototype.fixed32(v)` / `sfixed32(v)`: append a little-endian 32-bit integer. *>
fn Value? native_writer_fixed32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, callee.native_name)!;
	uint v = (uint)vm.to_int32(arg(args, 0))!;
	vm.writer_ensure(w, 4)!;
	write_le32(w.data + w.pos, v);
	w.pos += 4;
	return this_value;
}

<* `BinaryWriter.prototype.fixed64(v)` / `sfixed64(v)`: append a little-endian 64-bit integer. *>
fn Value? native_writer_fixed64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, callee.native_name)!;
	ulong v = vm.to_uint64(arg(args, 0))!;
	vm.writer_ensure(w, 8)!;
	write_le64(w.data + w.pos, v);
	w.pos += 8;
	return this_value;
}

<* `BinaryWriter.prototype.float32(v)`: append a little-endian IEEE 754 binary32 float. *>
fn Value? native_writer_float32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "float32")!;
	float f = (float)vm.to_number(arg(args, 0))!;
	vm.writer_ensure(w, 4)!;
	write_le32(w.data + w.pos, bitcast(f, uint));
	w.pos += 4;
	return this_value;
}

<* `BinaryWriter.prototype.float64(v)`: append a little-endian IEEE 754 binary64 float. *>
fn Value? native_writer_float64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "float64")!;
	double d = vm.to_number(arg(args, 0))!;
	vm.writer_ensure(w, 8)!;
	write_le64(w.data + w.pos, bitcast(d, ulong));
	w.pos += 8;
	return this_value;
}

<* `BinaryWriter.prototype.bytes(arr)` (magic 1) and `rawBytes(arr)` (magic 0). *>
fn Value? native_writer_bytes(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	bool prefixed = callee.magic != 0;
	JsBinaryWriter* w = vm.this_writer(this_value, prefixed ? "bytes" : "rawBytes")!;
	ByteSlice slice = vm.extract_bytes(arg(args, 0), UNDEFINED, UNDEFINED)!;
	vm.writer_append_bytes(w, slice.data, slice.len, prefixed)!;
	return this_value;
}

<* `BinaryWriter.prototype.string(str)` (magic 1) and `utf8(str)` (magic 0). *>
fn Value? native_writer_string(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	bool prefixed = callee.magic != 0;
	JsBinaryWriter* w = vm.this_writer(this_value, prefixed ? "string" : "utf8")!;
	JsString* s = vm.to_string(arg(args, 0))!;
	if (s.len == 0)
	{
		if (prefixed) vm.writer_varint32(w, 0)!;
		return this_value;
	}
	@pool()
	{
		DString out;
		out.tinit((sz)s.len);
		s.to_utf8(&out);
		String utf8 = out.str_view();
		if (utf8.len > MAX_WRITER_CAP) return vm.throw_error(RANGE_ERROR, "BinaryWriter buffer overflow")~;
		vm.writer_append_bytes(w, utf8.ptr, (uint)utf8.len, prefixed)!;
	};
	return this_value;
}

<* `BinaryWriter.prototype.reset()`: rewind write cursor to 0 without freeing capacity. *>
fn Value? native_writer_reset(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "reset")!;
	w.pos = 0;
	return this_value;
}

<* `BinaryWriter.prototype.finish()`: return a new Uint8Array copying written bytes `[0, pos)`. *>
fn Value? native_writer_finish(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryWriter* w = vm.this_writer(this_value, "finish")!;
	return vm.new_uint8_copy(w.data, w.pos);
}

<* `BinaryWriter.encodeUtf8(str)`: encode a string to a new Uint8Array of UTF-8 bytes. *>
fn Value? native_writer_encode_utf8(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsString* s = vm.to_string(arg(args, 0))!;
	if (s.len == 0) return vm.new_uint8_copy(null, 0);
	@pool()
	{
		DString out;
		out.tinit((sz)s.len);
		s.to_utf8(&out);
		String utf8 = out.str_view();
		if (utf8.len > MAX_WRITER_CAP) return vm.throw_error(RANGE_ERROR, "String too large to encode")~;
		return vm.new_uint8_copy(utf8.ptr, (uint)utf8.len);
	};
}

// ---- BinaryReader natives ----

<* `new BinaryReader(bytes, offset?, length?)` constructor. *>
fn Value? native_binary_reader(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	if (this_value != EMPTY) return vm.throw_error(TYPE_ERROR, "Constructor BinaryReader requires 'new'")~;
	ByteSlice slice = vm.extract_bytes(arg(args, 0), arg(args, 1), arg(args, 2))!;
	JsBinaryReader* r = (JsBinaryReader*)vm.heap.new_object(vm.binary_reader_proto, BINARY_READER, JsBinaryReader::size) ?? vm.oom()~!;
	r.buffer = slice.buffer;
	r.data = slice.data;
	r.pos = 0;
	r.end = slice.len;
	return object_value(r);
}

<* `BinaryReader.prototype.eof()`: return whether the cursor has reached the end. *>
fn Value? native_reader_eof(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "eof")!;
	return boolean(r.pos >= r.end);
}

<* `BinaryReader.prototype.pos` getter. *>
fn Value? native_reader_get_pos(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "pos")!;
	return number((double)r.pos);
}

<* `BinaryReader.prototype.pos` setter, bounds-checked to `[0, end]`. *>
fn Value? native_reader_set_pos(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "pos")!;
	double d = vm.to_number(arg(args, 0))!;
	if (d != d || d < 0 || d != math::floor(d) || d > (double)r.end)
	{
		return vm.throw_error(RANGE_ERROR, "BinaryReader pos out of bounds")~;
	}
	r.pos = (uint)d;
	return UNDEFINED;
}

<* `BinaryReader.prototype.length` getter. *>
fn Value? native_reader_length(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "length")!;
	return number((double)r.end);
}

<* `BinaryReader.prototype.remaining` getter. *>
fn Value? native_reader_remaining(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "remaining")!;
	return number((double)(r.end - r.pos));
}

<* `BinaryReader.prototype.u8()`: read one unsigned byte. *>
fn Value? native_reader_u8(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "u8")!;
	char* p = vm.reader_take(r, 1)!;
	return integer((int)*p);
}

<* `BinaryReader.prototype.uint32()`: read an unsigned 32-bit varint. *>
fn Value? native_reader_uint32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "uint32")!;
	return number((double)vm.reader_varint32(r)!);
}

<* `BinaryReader.prototype.int32()`: read a signed 32-bit varint. *>
fn Value? native_reader_int32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "int32")!;
	return integer((int)vm.reader_varint32(r)!);
}

<* `BinaryReader.prototype.uint64()`: read an unsigned 64-bit varint as a JS number. *>
fn Value? native_reader_uint64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "uint64")!;
	return number((double)vm.reader_varint64(r)!);
}

<* `BinaryReader.prototype.int64()`: read a signed 64-bit varint as a JS number. *>
fn Value? native_reader_int64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "int64")!;
	return number((double)(long)vm.reader_varint64(r)!);
}

<* `BinaryReader.prototype.sint32()`: read a zigzag-encoded signed 32-bit varint. *>
fn Value? native_reader_sint32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "sint32")!;
	uint z = vm.reader_varint32(r)!;
	return integer((int)((z >> 1) ^ (0u - (z & 1u))));
}

<* `BinaryReader.prototype.sint64()`: read a zigzag-encoded signed 64-bit varint. *>
fn Value? native_reader_sint64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "sint64")!;
	ulong z = vm.reader_varint64(r)!;
	return number((double)(long)((z >> 1) ^ (0UL - (z & 1UL))));
}

<* `BinaryReader.prototype.bool()`: read a varint and return whether it is non-zero. *>
fn Value? native_reader_bool(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "bool")!;
	return boolean(vm.reader_varint64(r)! != 0);
}

<* `BinaryReader.prototype.fixed32()`: read a little-endian unsigned 32-bit integer. *>
fn Value? native_reader_fixed32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "fixed32")!;
	return number((double)read_le32(vm.reader_take(r, 4)!));
}

<* `BinaryReader.prototype.sfixed32()`: read a little-endian signed 32-bit integer. *>
fn Value? native_reader_sfixed32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "sfixed32")!;
	return integer((int)read_le32(vm.reader_take(r, 4)!));
}

<* `BinaryReader.prototype.fixed64()`: read a little-endian unsigned 64-bit integer. *>
fn Value? native_reader_fixed64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "fixed64")!;
	return number((double)read_le64(vm.reader_take(r, 8)!));
}

<* `BinaryReader.prototype.sfixed64()`: read a little-endian signed 64-bit integer. *>
fn Value? native_reader_sfixed64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "sfixed64")!;
	return number((double)(long)read_le64(vm.reader_take(r, 8)!));
}

<* `BinaryReader.prototype.float32()`: read a little-endian IEEE 754 binary32 float. *>
fn Value? native_reader_float32(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "float32")!;
	return double_value((double)bitcast(read_le32(vm.reader_take(r, 4)!), float));
}

<* `BinaryReader.prototype.float64()`: read a little-endian IEEE 754 binary64 float. *>
fn Value? native_reader_float64(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "float64")!;
	return double_value(bitcast(read_le64(vm.reader_take(r, 8)!), double));
}

<* `BinaryReader.prototype.bytes()`: read a length-prefixed byte slice into a new Uint8Array. *>
fn Value? native_reader_bytes(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "bytes")!;
	uint len = vm.reader_len_prefix(r)!;
	Value out = vm.new_uint8_copy(len ? r.data + r.pos : null, len)!;
	r.pos += len;
	return out;
}

<* `BinaryReader.prototype.rawBytes(len)`: read `len` bytes into a new Uint8Array. *>
fn Value? native_reader_raw_bytes(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "rawBytes")!;
	uint len = vm.reader_arg_len(r, arg(args, 0), "rawBytes")!;
	Value out = vm.new_uint8_copy(len ? r.data + r.pos : null, len)!;
	r.pos += len;
	return out;
}

<* `BinaryReader.prototype.string()`: read a length-prefixed UTF-8 string. *>
fn Value? native_reader_string(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "string")!;
	uint len = vm.reader_len_prefix(r)!;
	Value out = vm.decode_utf8_bytes(len ? r.data + r.pos : null, len)!;
	r.pos += len;
	return out;
}

<* `BinaryReader.prototype.utf8(len)`: read `len` bytes and decode as a UTF-8 string. *>
fn Value? native_reader_utf8(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "utf8")!;
	uint len = vm.reader_arg_len(r, arg(args, 0), "utf8")!;
	Value out = vm.decode_utf8_bytes(len ? r.data + r.pos : null, len)!;
	r.pos += len;
	return out;
}

<* `BinaryReader.prototype.subreader()`: read a length prefix and return a zero-copy child reader. *>
fn Value? native_reader_subreader(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "subreader")!;
	uint len = vm.reader_len_prefix(r)!;
	JsBinaryReader* sub = (JsBinaryReader*)vm.heap.new_object(vm.binary_reader_proto, BINARY_READER, JsBinaryReader::size) ?? vm.oom()~!;
	sub.buffer = r.buffer;
	sub.data = len ? r.data + r.pos : null;
	sub.pos = 0;
	sub.end = len;
	r.pos += len;
	return object_value(sub);
}

<* `BinaryReader.prototype.skip(wire)`: skip one protobuf field of wire type 0, 1, 2, or 5. *>
fn Value? native_reader_skip(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsBinaryReader* r = vm.this_reader(this_value, "skip")!;
	Value wire_arg = arg(args, 0);
	double d = vm.to_number(wire_arg)!;
	if (d != d || d != math::floor(d) || d < 0 || d > 7)
	{
		return vm.throw_error(RANGE_ERROR, "Invalid wire type %s", vm.describe(wire_arg))~;
	}
	switch ((WireType)(int)d)
	{
		case VARINT:
			(void)vm.reader_varint64(r)!;
		case FIXED64:
			(void)vm.reader_take(r, 8)!;
		case LEN:
			uint len = vm.reader_len_prefix(r)!;
			r.pos += len;
		case FIXED32:
			(void)vm.reader_take(r, 4)!;
		default:
			return vm.throw_error(RANGE_ERROR, "Invalid wire type %d", (int)d)~;
	}
	return UNDEFINED;
}

<* `BinaryReader.decodeUtf8(bytes, offset?, length?)`: decode UTF-8 bytes from a buffer view. *>
fn Value? native_reader_decode_utf8(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	ByteSlice slice = vm.extract_bytes(arg(args, 0), arg(args, 1), arg(args, 2))!;
	return vm.decode_utf8_bytes(slice.data, slice.len);
}

// ---- Registration ----

<*
 Register the native BinaryWriter and BinaryReader constructors and prototypes on the global object.

 @return? OUT_OF_MEMORY
*>
fn void? Vm.init_binary(&self)
{
	self.binary_writer_proto = self.heap.new_object(self.object_proto)!;
	JsObject* wp = self.binary_writer_proto;
	JsFunction* writer_ctor = self.define_constructor("BinaryWriter", &native_binary_writer, 0, wp)!;
	self.define_native(writer_ctor, "encodeUtf8", &native_writer_encode_utf8, 1)!;
	self.define_getter(wp, "length", &native_writer_pos)!;
	self.define_getter(wp, "pos", &native_writer_pos)!;
	self.define_native(wp, "u8", &native_writer_u8, 1)!;
	self.define_native(wp, "varint32", &native_writer_varint32, 1)!;
	self.define_native(wp, "varint64", &native_writer_varint64, 1)!;
	self.define_native(wp, "zigzag32", &native_writer_zigzag32, 1)!;
	self.define_native(wp, "zigzag64", &native_writer_zigzag64, 1)!;
	self.define_native(wp, "tag", &native_writer_tag, 2)!;
	self.define_native(wp, "fixed32", &native_writer_fixed32, 1)!;
	self.define_native(wp, "sfixed32", &native_writer_fixed32, 1)!;
	self.define_native(wp, "fixed64", &native_writer_fixed64, 1)!;
	self.define_native(wp, "sfixed64", &native_writer_fixed64, 1)!;
	self.define_native(wp, "float32", &native_writer_float32, 1)!;
	self.define_native(wp, "float64", &native_writer_float64, 1)!;
	self.define_native(wp, "bytes", &native_writer_bytes, 1)!.magic = 1;
	self.define_native(wp, "rawBytes", &native_writer_bytes, 1)!.magic = 0;
	self.define_native(wp, "string", &native_writer_string, 1)!.magic = 1;
	self.define_native(wp, "utf8", &native_writer_string, 1)!.magic = 0;
	self.define_native(wp, "reset", &native_writer_reset, 0)!;
	self.define_native(wp, "finish", &native_writer_finish, 0)!;

	self.binary_reader_proto = self.heap.new_object(self.object_proto)!;
	JsObject* rp = self.binary_reader_proto;
	JsFunction* reader_ctor = self.define_constructor("BinaryReader", &native_binary_reader, 1, rp)!;
	self.define_native(reader_ctor, "decodeUtf8", &native_reader_decode_utf8, 1)!;
	self.define_getter_setter(rp, "pos", &native_reader_get_pos, &native_reader_set_pos)!;
	self.define_getter(rp, "length", &native_reader_length)!;
	self.define_getter(rp, "remaining", &native_reader_remaining)!;
	self.define_native(rp, "eof", &native_reader_eof, 0)!;
	self.define_native(rp, "u8", &native_reader_u8, 0)!;
	self.define_native(rp, "uint32", &native_reader_uint32, 0)!;
	self.define_native(rp, "int32", &native_reader_int32, 0)!;
	self.define_native(rp, "uint64", &native_reader_uint64, 0)!;
	self.define_native(rp, "int64", &native_reader_int64, 0)!;
	self.define_native(rp, "sint32", &native_reader_sint32, 0)!;
	self.define_native(rp, "sint64", &native_reader_sint64, 0)!;
	self.define_native(rp, "bool", &native_reader_bool, 0)!;
	self.define_native(rp, "fixed32", &native_reader_fixed32, 0)!;
	self.define_native(rp, "sfixed32", &native_reader_sfixed32, 0)!;
	self.define_native(rp, "fixed64", &native_reader_fixed64, 0)!;
	self.define_native(rp, "sfixed64", &native_reader_sfixed64, 0)!;
	self.define_native(rp, "float32", &native_reader_float32, 0)!;
	self.define_native(rp, "float64", &native_reader_float64, 0)!;
	self.define_native(rp, "bytes", &native_reader_bytes, 0)!;
	self.define_native(rp, "rawBytes", &native_reader_raw_bytes, 1)!;
	self.define_native(rp, "string", &native_reader_string, 0)!;
	self.define_native(rp, "utf8", &native_reader_utf8, 1)!;
	self.define_native(rp, "subreader", &native_reader_subreader, 0)!;
	self.define_native(rp, "skip", &native_reader_skip, 1)!;
}
