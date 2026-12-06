<*
 First-class immutable float32 vector values (vec2, vec3, vec4) for fastjs.
*>
module fastjs::rt;
import std::math, std::core::dstring;

<* An immutable 2-, 3-, or 4-component float32 vector value. *>
struct JsVec
{
	<* GC block header. *>
	inline GcHeader header;
	<* Number of active components (2, 3, or 4). *>
	char dims;
	<* Component lanes (x, y, z, w); lanes at or above dims are always 0.0f. *>
	float[<4>] v;
}

<* Element-wise unary vector methods dispatched through JsFunction.magic. *>
enum VecUnaryOp : char
{
	ABS,
	FLOOR,
	CEIL,
	ROUND,
}

<*
 Allocate a new immutable vector on the GC heap, zeroing lanes at or above dims.

 @param dims : "Number of active components (2, 3, or 4)"
 @param v : "Component values; lanes >= dims are cleared to 0"
 @require dims >= 2 && dims <= 4 : "Vector dimensions must be 2, 3, or 4"

 @return "The newly allocated vector, owned by the heap"
 @return? OUT_OF_MEMORY
*>
fn JsVec*? Heap.new_vec(&self, char dims, float[<4>] v)
{
	JsVec* vec = self.alloc(VEC, JsVec::size)!;
	vec.dims = dims;
	for (char i = dims; i < 4; i++) v[i] = 0.0f;
	vec.v = v;
	return vec;
}

<* Allocate a vector on the VM heap and wrap it as a Value, throwing on OOM. *>
fn Value? make_vec(Vm* vm, char dims, float[<4>] v) @inline @local
{
	return vec_value(vm.heap.new_vec(dims, v) ?? vm.oom()~!);
}

<* Sum of squared active components in double precision. *>
fn double vec_len_sq(JsVec* vec) @inline @local
{
	double sum = 0;
	for (char i = 0; i < vec.dims; i++)
	{
		double c = (double)vec.v[i];
		sum += c * c;
	}
	return sum;
}

<*
 Value equality for two vectors: equal dimensions and equal active components (NaN != NaN, -0 == 0).

 @param [&in] a : "First vector"
 @param [&in] b : "Second vector"

 @return "True if a and b have the same dimensions and all active lanes compare equal"
*>
fn bool vec_equals(JsVec* a, JsVec* b)
{
	if (a.dims != b.dims) return false;
	for (char i = 0; i < a.dims; i++)
	{
		if (a.v[i] != b.v[i]) return false;
	}
	return true;
}

<*
 Value-based hash for Map and Set keys, normalizing -0 to +0 and NaN to a single bit pattern.

 @param [&in] vec : "Vector to hash"

 @return "Non-zero 32-bit hash matching value equality"
*>
fn uint vec_hash(JsVec* vec)
{
	uint h = 2166136261 ^ (uint)vec.dims;
	h *= 16777619;
	for (char i = 0; i < vec.dims; i++)
	{
		float c = vec.v[i];
		if (c == 0.0f) c = 0.0f;
		if (c != c) c = float::nan;
		h ^= bitcast(c, uint);
		h *= 16777619;
	}
	return h | 1;
}

<* Format a single float32 with the shortest decimal digits that round-trip back to f. *>
fn String format_float(float f, char[] buf) @local
{
	if (f != f) return "NaN";
	if (f == 0.0f) return "0";
	if (f == float::inf) return "Infinity";
	if (f == -float::inf) return "-Infinity";
	usz pos = 0;
	if (f < 0.0f)
	{
		buf[pos++] = '-';
		f = -f;
	}
	if (f < 16777216.0f && f == math::floor(f))
	{
		uint v = (uint)f;
		char[12] rev;
		usz k = 0;
		while (v)
		{
			rev[k++] = (char)('0' + v % 10);
			v /= 10;
		}
		while (k) buf[pos++] = rev[--k];
		return (String)buf[:pos];
	}
	// Nine significant digits uniquely identify every binary32 float.
	char[40] tmp;
	CInt len = 0;
	for (CInt p = 0; p <= 8; p++)
	{
		len = snprintf(&tmp, tmp.len, "%.*e", p, (double)f);
		if (try back = ((String)tmp[:len]).to_float())
		{
			if (back == f) break;
		}
	}
	char[16] digits;
	int k = 0;
	usz i = 0;
	while (tmp[i] != 'e')
	{
		if (tmp[i] != '.') digits[k++] = tmp[i];
		i++;
	}
	i++;
	bool neg_exp = tmp[i] == '-';
	i++;
	int exp = 0;
	while (i < (usz)len) exp = exp * 10 + (tmp[i++] - '0');
	if (neg_exp) exp = -exp;
	while (k > 1 && digits[k - 1] == '0') k--;
	int n = exp + 1;
	switch
	{
		case k <= n && n <= 21:
			foreach (c : digits[:k]) buf[pos++] = c;
			for (int z = 0; z < n - k; z++) buf[pos++] = '0';
		case 0 < n && n <= 21:
			foreach (c : digits[:n]) buf[pos++] = c;
			buf[pos++] = '.';
			foreach (c : digits[n..k - 1]) buf[pos++] = c;
		case -6 < n && n <= 0:
			buf[pos++] = '0';
			buf[pos++] = '.';
			for (int z = 0; z < -n; z++) buf[pos++] = '0';
			foreach (c : digits[:k]) buf[pos++] = c;
		default:
			buf[pos++] = digits[0];
			if (k > 1)
			{
				buf[pos++] = '.';
				foreach (c : digits[1..k - 1]) buf[pos++] = c;
			}
			buf[pos++] = 'e';
			buf[pos++] = n - 1 < 0 ? '-' : '+';
			int e = n - 1 < 0 ? 1 - n : n - 1;
			char[5] rev;
			usz r = 0;
			do
			{
				rev[r++] = (char)('0' + e % 10);
				e /= 10;
			} while (e);
			while (r) buf[pos++] = rev[--r];
	}
	return (String)buf[:pos];
}

<*
 Append a vector formatted like `vec3(1, 2, 3)` with shortest float components to out.

 @param [&in] vec : "Vector to format"
 @param [&inout] out : "Destination buffer"
*>
fn void vec_format(JsVec* vec, DString* out)
{
	out.appendf("vec%d(", (int)vec.dims);
	char[40] buf;
	for (char i = 0; i < vec.dims; i++)
	{
		if (i > 0) out.append(", ");
		out.append(format_float(vec.v[i], &buf));
	}
	out.append(')');
}

<*
 Convert a vector to its JS string form (e.g. `"vec3(1, 2, 3)"`).

 @param [&in] vec : "Vector to stringify"

 @return "The newly allocated JS string, owned by the heap"
 @return? THROWN
*>
fn JsString*? Vm.vec_to_string(&self, JsVec* vec)
{
	@pool()
	{
		DString out;
		out.tinit();
		vec_format(vec, &out);
		return self.heap.string_from_latin1(out.str_view()) ?? self.oom()~;
	};
}

// ---- arithmetic operators ----

<*
 Handle the `+` operator when at least one operand is a vector: string concat, vec + vec, or vec + scalar.

 @param a : "Left operand"
 @param b : "Right operand"
 @require a.is_vec() || b.is_vec() : "At least one operand must be a vector"

 @return "Resulting vector or concatenated string"
 @return? THROWN
*>
fn Value? Vm.vec_add(&self, Value a, Value b)
{
	if (a.is_vec() && b.is_vec())
	{
		JsVec* va = a.as_vec();
		JsVec* vb = b.as_vec();
		if (va.dims != vb.dims)
		{
			return self.throw_error(TYPE_ERROR, "Cannot add vec%d and vec%d", (int)va.dims, (int)vb.dims)~;
		}
		return make_vec(self, va.dims, va.v + vb.v);
	}
	if (a.is_string() || b.is_string())
	{
		JsString* sa = a.is_vec() ? self.vec_to_string(a.as_vec())! : self.to_string(a)!;
		JsString* sb = b.is_vec() ? self.vec_to_string(b.as_vec())! : self.to_string(b)!;
		return string_value(self.heap.concat(sa, sb) ?? self.oom()~);
	}
	Value other = a.is_vec() ? b : a;
	float scalar;
	if (other.is_number())
	{
		scalar = (float)other.as_number();
	}
	else
	{
		Value prim = self.to_primitive(other, false, true)!;
		if (prim.is_string())
		{
			JsString* sa = a.is_vec() ? self.vec_to_string(a.as_vec())! : prim.as_string();
			JsString* sb = b.is_vec() ? self.vec_to_string(b.as_vec())! : prim.as_string();
			return string_value(self.heap.concat(sa, sb) ?? self.oom()~);
		}
		scalar = (float)self.to_number(prim)!;
	}
	JsVec* vec = a.is_vec() ? a.as_vec() : b.as_vec();
	float[<4>] sv = { scalar, scalar, scalar, scalar };
	return make_vec(self, vec.dims, vec.v + sv);
}

<*
 Handle SUB, MUL, DIV, and MOD when at least one operand is a vector (vec op vec, vec op scalar, scalar op vec).

 @param op : "Binary arithmetic opcode"
 @param a : "Left operand"
 @param b : "Right operand"
 @require a.is_vec() || b.is_vec() : "At least one operand must be a vector"

 @return "Resulting vector"
 @return? THROWN
*>
fn Value? Vm.vec_arith(&self, Op op, Value a, Value b)
{
	switch (op)
	{
		case SUB:
		case MUL:
		case DIV:
		case MOD:
			break;
		default:
			return self.throw_error(TYPE_ERROR, "Unsupported operator on vector")~;
	}
	char dims;
	float[<4>] lv;
	float[<4>] rv;
	if (a.is_vec() && b.is_vec())
	{
		JsVec* va = a.as_vec();
		JsVec* vb = b.as_vec();
		if (va.dims != vb.dims)
		{
			return self.throw_error(TYPE_ERROR, "Cannot combine vec%d and vec%d", (int)va.dims, (int)vb.dims)~;
		}
		dims = va.dims;
		lv = va.v;
		rv = vb.v;
	}
	else if (a.is_vec())
	{
		float s = (float)(b.is_number() ? b.as_number() : self.to_number(b)!);
		JsVec* va = a.as_vec();
		dims = va.dims;
		lv = va.v;
		rv = { s, s, s, s };
	}
	else
	{
		float s = (float)(a.is_number() ? a.as_number() : self.to_number(a)!);
		JsVec* vb = b.as_vec();
		dims = vb.dims;
		lv = { s, s, s, s };
		rv = vb.v;
	}
	float[<4>] res;
	switch (op)
	{
		case SUB:
			res = lv - rv;
		case MUL:
			res = lv * rv;
		case DIV:
			for (char i = 0; i < dims; i++) res[i] = lv[i] / rv[i];
		case MOD:
			for (char i = 0; i < dims; i++) res[i] = lv[i] % rv[i];
		default:
			unreachable("validated above");
	}
	return make_vec(self, dims, res);
}

<*
 Negate every active lane of a vector, keeping unused lanes at 0.

 @param [&in] a : "Vector to negate"

 @return "A new vector with negated active components"
 @return? THROWN
*>
fn Value? Vm.vec_neg(&self, JsVec* a)
{
	return make_vec(self, a.dims, -a.v);
}

// ---- property access & swizzles ----

<* Fast equality test between a JS string and an ASCII literal. *>
fn bool str_eq_ascii(JsString* s, String lit) @inline @local
{
	if (s.wide || s.len != lit.len) return false;
	return mem::equals(s.chars, lit.ptr, lit.len);
}

<* Map one swizzle character in either the xyzw or rgba set to its lane index, or -1. *>
fn int swizzle_lane(char c, bool rgba) @inline @local
{
	if (rgba)
	{
		switch (c)
		{
			case 'r': return 0;
			case 'g': return 1;
			case 'b': return 2;
			case 'a': return 3;
			default: return -1;
		}
	}
	switch (c)
	{
		case 'x': return 0;
		case 'y': return 1;
		case 'z': return 2;
		case 'w': return 3;
		default: return -1;
	}
}

<* Parse a 1..4-char xyzw or rgba swizzle whose lanes are all < dims; returns length or 0 if invalid. *>
fn char parse_swizzle(JsString* s, char dims, char[4]* lanes) @local
{
	if (s.wide || s.len == 0 || s.len > 4) return 0;
	char[] chars = s.narrow_units();
	bool rgba = chars[0] == 'r' || chars[0] == 'g' || chars[0] == 'b' || chars[0] == 'a';
	foreach (i, c : chars)
	{
		int lane = swizzle_lane(c, rgba);
		if (lane < 0 || lane >= (int)dims) return 0;
		(*lanes)[i] = (char)lane;
	}
	return (char)chars.len;
}

<*
 Read a property, index, or swizzle from a vector, falling through to Vec.prototype.

 @param [&inout] vec : "Target vector"
 @param key : "Canonical property key (int, atom string, or symbol)"

 @return "The property value, swizzled vector, prototype method, or UNDEFINED"
 @return? THROWN
*>
fn Value? Vm.vec_get(&self, JsVec* vec, Value key)
{
	if (key.is_int())
	{
		int idx = key.as_int();
		if (idx >= 0 && idx < (int)vec.dims) return number((double)vec.v[idx]);
		return UNDEFINED;
	}
	if (key.is_string())
	{
		JsString* s = key.as_string();
		if (key == self.atoms.length || str_eq_ascii(s, "length")) return integer((int)vec.dims);
		if (str_eq_ascii(s, "len")) return number(math::sqrt(vec_len_sq(vec)));
		if (str_eq_ascii(s, "lenSq")) return number(vec_len_sq(vec));
		char[4] lanes;
		char swiz_len = parse_swizzle(s, vec.dims, &lanes);
		if (swiz_len == 1) return number((double)vec.v[lanes[0]]);
		if (swiz_len > 1)
		{
			float[<4>] swizzled;
			for (char i = 0; i < swiz_len; i++) swizzled[i] = vec.v[lanes[i]];
			return make_vec(self, swiz_len, swizzled);
		}
		return self.get_from(self.vec_proto, key, vec_value(vec));
	}
	if (key == self.sym_iterator || key.is_symbol())
	{
		return self.get_from(self.vec_proto, key, vec_value(vec));
	}
	return UNDEFINED;
}

<*
 Test whether a vector has an index, length/len/lenSq, valid swizzle, or Vec.prototype property.

 @param [&in] vec : "Target vector"
 @param key : "Canonical property key"

 @return "True when `key in vec` holds"
*>
fn bool Vm.vec_has(&self, JsVec* vec, Value key)
{
	if (key.is_int())
	{
		int idx = key.as_int();
		return idx >= 0 && idx < (int)vec.dims;
	}
	if (key.is_string())
	{
		JsString* s = key.as_string();
		if (key == self.atoms.length || str_eq_ascii(s, "length") || str_eq_ascii(s, "len") || str_eq_ascii(s, "lenSq"))
		{
			return true;
		}
		char[4] lanes;
		if (parse_swizzle(s, vec.dims, &lanes) > 0) return true;
	}
	for (JsObject* o = self.vec_proto; o; o = o.proto())
	{
		if (o.find_own(key)) return true;
	}
	return false;
}

<*
 Throw a TypeError for any attempted property assignment on an immutable vector.

 @param key : "Canonical property key being assigned"

 @return "Never returns a value; always returns THROWN"
 @return? THROWN
*>
fn Value? Vm.vec_set_error(&self, Value key)
{
	@pool()
	{
		if (key.is_string() || key.is_int() || key.is_symbol())
		{
			return self.throw_error(TYPE_ERROR, "Cannot assign to property '%s' of immutable vector", self.key_text(key))~;
		}
		return self.throw_error(TYPE_ERROR, "Cannot assign to property of immutable vector")~;
	};
}

// ---- native constructors & prototype methods ----

<* Unwrap `this_value` as a vector or throw a TypeError naming the method. *>
fn JsVec*? this_vec(Vm* vm, Value v, String method) @local
{
	if (!v.is_vec()) return vm.throw_error(TYPE_ERROR, "Vec.prototype.%s called on non-vector %s", method, vm.describe(v))~;
	return v.as_vec();
}

<* Unwrap an argument as a vector of expected_dims or throw a TypeError. *>
fn JsVec*? arg_vec(Vm* vm, Value v, char expected_dims, String method) @local
{
	if (!v.is_vec()) return vm.throw_error(TYPE_ERROR, "Vec.prototype.%s expected a vec%d argument, got %s", method, (int)expected_dims, vm.describe(v))~;
	JsVec* other = v.as_vec();
	if (other.dims != expected_dims)
	{
		return vm.throw_error(TYPE_ERROR, "Vec.prototype.%s dimension mismatch: vec%d vs vec%d", method, (int)expected_dims, (int)other.dims)~;
	}
	return other;
}

<* Extract either a matching-dim vector's lanes or a broadcast scalar into a 4-float vector. *>
fn float[<4>]? arg_vec_or_scalar(Vm* vm, Value v, char expected_dims, String method) @local
{
	if (v.is_vec())
	{
		JsVec* other = v.as_vec();
		if (other.dims != expected_dims)
		{
			return vm.throw_error(TYPE_ERROR, "Vec.prototype.%s dimension mismatch: vec%d vs vec%d", method, (int)expected_dims, (int)other.dims)~;
		}
		return other.v;
	}
	float s = (float)vm.to_number(v)!;
	return { s, s, s, s };
}

<* Vec() base constructor; rejects direct calls so scripts use vec2/vec3/vec4. *>
fn Value? native_vec_base(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	return vm.throw_error(TYPE_ERROR, "Vec cannot be constructed directly; use vec2(), vec3(), or vec4()")~;
}

<* Vec.isVec(v): true if v is a vec2, vec3, or vec4 value. *>
fn Value? native_vec_is_vec(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	return boolean(arg(args, 0).is_vec());
}

<* vec2(...), vec3(...), vec4(...) constructor; callee.magic holds the target dimension (2, 3, or 4). *>
fn Value? native_vec_ctor(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	char dims = (char)callee.magic;
	if (args.len == 0) return make_vec(vm, dims, { 0, 0, 0, 0 });
	if (args.len == 1)
	{
		if (args[0].is_vec()) return make_vec(vm, dims, args[0].as_vec().v);
		float s = (float)vm.to_number(args[0])!;
		return make_vec(vm, dims, { s, s, s, s });
	}
	float[<4>] buf;
	int count = 0;
	foreach (a : args)
	{
		if (a.is_vec())
		{
			JsVec* src = a.as_vec();
			if (count + (int)src.dims > (int)dims)
			{
				return vm.throw_error(TYPE_ERROR, "vec%d() expected %d components, got too many", (int)dims, (int)dims)~;
			}
			for (char i = 0; i < src.dims; i++) buf[count++] = src.v[i];
			continue;
		}
		if (count >= (int)dims)
		{
			return vm.throw_error(TYPE_ERROR, "vec%d() expected %d components, got too many", (int)dims, (int)dims)~;
		}
		buf[count++] = (float)vm.to_number(a)!;
	}
	if (count != (int)dims)
	{
		return vm.throw_error(TYPE_ERROR, "vec%d() expected %d components, got %d", (int)dims, (int)dims, count)~;
	}
	return make_vec(vm, dims, buf);
}

<* Safe normalization: returns the zero vector when lenSq < 1e-18. *>
fn Value? native_vec_norm(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, "norm")!;
	double len_sq = vec_len_sq(a);
	if (len_sq < 1e-18) return make_vec(vm, a.dims, { 0, 0, 0, 0 });
	double inv = 1.0 / math::sqrt(len_sq);
	float[<4>] out;
	for (char i = 0; i < a.dims; i++) out[i] = (float)((double)a.v[i] * inv);
	return make_vec(vm, a.dims, out);
}

<* Dot product of two equal-dimension vectors. *>
fn Value? native_vec_dot(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, "dot")!;
	JsVec* b = arg_vec(vm, arg(args, 0), a.dims, "dot")!;
	double sum = 0;
	for (char i = 0; i < a.dims; i++) sum += (double)a.v[i] * (double)b.v[i];
	return number(sum);
}

<* 3D cross product; requires both operands to be vec3. *>
fn Value? native_vec_cross(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, "cross")!;
	if (a.dims != 3) return vm.throw_error(TYPE_ERROR, "Vec.prototype.cross requires vec3, got vec%d", (int)a.dims)~;
	JsVec* b = arg_vec(vm, arg(args, 0), 3, "cross")!;
	float[<4>] out = {
		a.v[1] * b.v[2] - a.v[2] * b.v[1],
		a.v[2] * b.v[0] - a.v[0] * b.v[2],
		a.v[0] * b.v[1] - a.v[1] * b.v[0],
		0.0f,
	};
	return make_vec(vm, 3, out);
}

<* Linear interpolation between two equal-dimension vectors. *>
fn Value? native_vec_lerp(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, "lerp")!;
	JsVec* b = arg_vec(vm, arg(args, 0), a.dims, "lerp")!;
	double t = vm.to_number(arg(args, 1))!;
	float[<4>] out;
	for (char i = 0; i < a.dims; i++) out[i] = (float)((double)a.v[i] + ((double)b.v[i] - (double)a.v[i]) * t);
	return make_vec(vm, a.dims, out);
}

<* Frame-rate-independent exponential damping: lerp(other, 1 - exp(-rate * dt)). *>
fn Value? native_vec_damp(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, "damp")!;
	JsVec* b = arg_vec(vm, arg(args, 0), a.dims, "damp")!;
	double rate = vm.to_number(arg(args, 1))!;
	double dt = vm.to_number(arg(args, 2))!;
	double t = 1.0 - math::exp(-rate * dt);
	float[<4>] out;
	for (char i = 0; i < a.dims; i++) out[i] = (float)((double)a.v[i] + ((double)b.v[i] - (double)a.v[i]) * t);
	return make_vec(vm, a.dims, out);
}

<* Euclidean distance (magic 0) or squared distance (magic 1) to another equal-dim vector. *>
fn Value? native_vec_dist(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	bool squared = callee.magic != 0;
	String name = squared ? "distSq" : "dist";
	JsVec* a = this_vec(vm, this_value, name)!;
	JsVec* b = arg_vec(vm, arg(args, 0), a.dims, name)!;
	double sum = 0;
	for (char i = 0; i < a.dims; i++)
	{
		double d = (double)a.v[i] - (double)b.v[i];
		sum += d * d;
	}
	return number(squared ? sum : math::sqrt(sum));
}

<* Component-wise min (magic 0) or max (magic 1) against a vector or scalar. *>
fn Value? native_vec_minmax(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	bool is_max = callee.magic != 0;
	String name = is_max ? "max" : "min";
	JsVec* a = this_vec(vm, this_value, name)!;
	float[<4>] b = arg_vec_or_scalar(vm, arg(args, 0), a.dims, name)!;
	float[<4>] out;
	for (char i = 0; i < a.dims; i++)
	{
		float x = a.v[i];
		float y = b[i];
		if (x != x || y != y)
		{
			out[i] = float::nan;
		}
		else
		{
			out[i] = is_max ? (x > y ? x : y) : (x < y ? x : y);
		}
	}
	return make_vec(vm, a.dims, out);
}

<* Component-wise clamp against vector or scalar bounds. *>
fn Value? native_vec_clamp(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, "clamp")!;
	float[<4>] lo = arg_vec_or_scalar(vm, arg(args, 0), a.dims, "clamp")!;
	float[<4>] hi = arg_vec_or_scalar(vm, arg(args, 1), a.dims, "clamp")!;
	float[<4>] out;
	for (char i = 0; i < a.dims; i++)
	{
		float x = a.v[i];
		float l = lo[i];
		float h = hi[i];
		if (x != x || l != l || h != h)
		{
			out[i] = float::nan;
		}
		else
		{
			if (x < l) x = l;
			if (x > h) x = h;
			out[i] = x;
		}
	}
	return make_vec(vm, a.dims, out);
}

<* Component-wise abs, floor, ceil, or JS-semantics round, selected by VecUnaryOp in callee.magic. *>
fn Value? native_vec_unary(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	VecUnaryOp op = VecUnaryOp::from_ordinal(callee.magic);
	String[VecUnaryOp::len] names = { "abs", "floor", "ceil", "round" };
	JsVec* a = this_vec(vm, this_value, names[op.ordinal])!;
	float[<4>] out;
	for (char i = 0; i < a.dims; i++)
	{
		switch (op)
		{
			case ABS: out[i] = math::abs(a.v[i]);
			case FLOOR: out[i] = math::floor(a.v[i]);
			case CEIL: out[i] = math::ceil(a.v[i]);
			case ROUND: out[i] = (float)js_round((double)a.v[i]);
		}
	}
	return make_vec(vm, a.dims, out);
}

<* Return a copy with lane callee.magic replaced; throws RangeError if the lane exceeds dims. *>
fn Value? native_vec_with(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	int lane = callee.magic;
	String[4] names = { "withX", "withY", "withZ", "withW" };
	JsVec* a = this_vec(vm, this_value, names[lane])!;
	if (lane >= (int)a.dims)
	{
		return vm.throw_error(RANGE_ERROR, "Vec.prototype.%s is out of range for vec%d", names[lane], (int)a.dims)~;
	}
	float val = (float)vm.to_number(arg(args, 0))!;
	float[<4>] out = a.v;
	out[lane] = val;
	return make_vec(vm, a.dims, out);
}

<* Convert a vector to a JS Array of length dims (used by both toArray and toJSON). *>
fn Value? native_vec_to_array(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, callee.magic ? "toJSON" : "toArray")!;
	JsArray* arr = vm.new_js_array(a.dims)!;
	for (char i = 0; i < a.dims; i++) arr.push(number((double)a.v[i]));
	return object_value(arr);
}

<* Return the vector's formatted string representation. *>
fn Value? native_vec_to_string(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	JsVec* a = this_vec(vm, this_value, "toString")!;
	return string_value(vm.vec_to_string(a)!);
}

<* Return an iterator yielding each active component in order. *>
fn Value? native_vec_iterator(Vm* vm, Value this_value, Value[] args, JsFunction* callee) @local
{
	(void)this_vec(vm, this_value, "[Symbol.iterator]")!;
	return vm.new_iterator(this_value, ARRAY_VALUES);
}

<*
 Register Vec, Vec.prototype methods, and global vec2/vec3/vec4 constructors on the VM.

 @return? OUT_OF_MEMORY
*>
fn void? Vm.init_vec(&self)
{
	Heap* h = &self.heap;
	self.vec_proto = h.new_object(self.object_proto)!;
	JsFunction* vec_ctor = self.define_constructor("Vec", &native_vec_base, 0, self.vec_proto)!;
	self.define_native(vec_ctor, "isVec", &native_vec_is_vec, 1)!;

	self.define_native(self.global, "vec2", &native_vec_ctor, 2)!.magic = 2;
	self.define_native(self.global, "vec3", &native_vec_ctor, 3)!.magic = 3;
	self.define_native(self.global, "vec4", &native_vec_ctor, 4)!.magic = 4;

	JsObject* p = self.vec_proto;
	self.define_native(p, "norm", &native_vec_norm, 0)!;
	self.define_native(p, "dot", &native_vec_dot, 1)!;
	self.define_native(p, "cross", &native_vec_cross, 1)!;
	self.define_native(p, "lerp", &native_vec_lerp, 2)!;
	self.define_native(p, "damp", &native_vec_damp, 3)!;
	self.define_native(p, "dist", &native_vec_dist, 1)!.magic = 0;
	self.define_native(p, "distSq", &native_vec_dist, 1)!.magic = 1;
	self.define_native(p, "min", &native_vec_minmax, 1)!.magic = 0;
	self.define_native(p, "max", &native_vec_minmax, 1)!.magic = 1;
	self.define_native(p, "clamp", &native_vec_clamp, 2)!;
	self.define_native(p, "abs", &native_vec_unary, 0)!.magic = VecUnaryOp.ABS.ordinal;
	self.define_native(p, "floor", &native_vec_unary, 0)!.magic = VecUnaryOp.FLOOR.ordinal;
	self.define_native(p, "ceil", &native_vec_unary, 0)!.magic = VecUnaryOp.CEIL.ordinal;
	self.define_native(p, "round", &native_vec_unary, 0)!.magic = VecUnaryOp.ROUND.ordinal;
	self.define_native(p, "withX", &native_vec_with, 1)!.magic = 0;
	self.define_native(p, "withY", &native_vec_with, 1)!.magic = 1;
	self.define_native(p, "withZ", &native_vec_with, 1)!.magic = 2;
	self.define_native(p, "withW", &native_vec_with, 1)!.magic = 3;
	self.define_native(p, "toArray", &native_vec_to_array, 0)!.magic = 0;
	self.define_native(p, "toJSON", &native_vec_to_array, 0)!.magic = 1;
	self.define_native(p, "toString", &native_vec_to_string, 0)!;
	JsFunction* iter = self.new_native("[Symbol.iterator]", &native_vec_iterator, 0)!;
	p.add(h, self.sym_iterator, object_value(iter), METHOD_PROP)!;
}
