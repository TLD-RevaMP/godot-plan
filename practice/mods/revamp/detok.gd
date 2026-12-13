extends RefCounted
## Turns a GDScript binary token file (.gdc, Godot 4.3+ "binary tokens" export) back into script text that Godot can
## compile. Runs on the player's machine, on the game's own files; nothing of the game is shipped with a mod.
##
## The format, from Godot's modules/gdscript/gdscript_tokenizer_buffer.cpp (TOKENIZER_VERSION 101 in Godot 4.8):
##   "GDSC", version u32, decompressed size u32 (0 = not compressed, else zstd follows)
##   counts u32 x4: identifiers, constants, line entries, tokens
##   identifiers: length u32, then UTF-32 characters with every byte XOR 0xb6
##   constants: Variants in Godot's binary serialization (what bytes_to_var reads)
##   line entries: (token index u32, line u32) x n, then (token index u32, column u32) x n, for the first token of
##     each line; the column gives the indentation (1 = none, one per tab or space)
##   tokens: 5 bytes (type byte, line u32) or 8 bytes (type | 0x80 | index << 8 as u32, line u32) when the token
##     points at an identifier or a constant
## Comments and blank lines are not in the file, so they are not in the result.

const VERSION := 101

# Token types in the order of GDScriptTokenizer::Token::Type (Godot 4.8). Text for those that are always the same.
const TEXT := [
	"", "", "", "", "<", "<=", ">", ">=", "==", "!=", "and", "or", "not", "&&", "||", "!", "&", "|", "~", "^", "<<",
	">>", "+", "-", "*", "**", "/", "%", "=", "+=", "-=", "*=", "**=", "/=", "%=", "<<=", ">>=", "&=", "|=", "^=",
	"if", "elif", "else", "for", "while", "break", "continue", "pass", "return", "match", "when", "as", "assert",
	"await", "breakpoint", "class", "class_name", "const", "enum", "extends", "func", "in", "is", "namespace",
	"preload", "self", "signal", "static", "super", "trait", "var", "void", "yield", "[", "]", "{", "}", "(", ")",
	",", ";", ".", "..", "...", ":", "$", "->", "_", "", "", "", "PI", "TAU", "INF", "NAN", "", "`", "?", "", "",
]
const ANNOTATION := 1
const IDENTIFIER := 2
const LITERAL := 3
const PERCENT := 27
const PERIOD := 82
const DOLLAR := 86
const ERROR := 98
const TK_MAX := 100

var error := ""


## The script's text, or "" with `error` set.
func to_source(data: PackedByteArray) -> String:
	if data.size() < 12 or data.slice(0, 4).get_string_from_ascii() != "GDSC":
		error = "not a binary token file"
		return ""
	var version := data.decode_u32(4)
	if version != VERSION:
		error = "token format %d, this reader knows %d" % [version, VERSION]
		return ""
	var size := data.decode_u32(8)
	var b := data.slice(12)
	if size != 0:
		b = b.decompress(size, FileAccess.COMPRESSION_ZSTD)
		if b.size() != size:
			error = "could not decompress"
			return ""

	var n_ids := b.decode_u32(0)
	var n_consts := b.decode_u32(4)
	var n_lines := b.decode_u32(8)
	var n_tokens := b.decode_u32(12)
	var p := 16

	var ids: Array[String] = []
	for i in n_ids:
		var length := b.decode_u32(p)
		p += 4
		var chars := PackedByteArray()
		chars.resize(length * 4)
		for j in length * 4:
			chars[j] = b[p + j] ^ 0xb6
		p += length * 4
		ids.append(chars.get_string_from_utf32())

	var consts: Array = []
	for i in n_consts:
		var v = bytes_to_var(b.slice(p))
		consts.append(v)
		p += var_to_bytes(v).size()   # the encoding is deterministic, so this is its length in the file

	var line_at := {}    # token index -> line
	var column_at := {}  # token index -> column
	for i in n_lines:
		line_at[b.decode_u32(p)] = b.decode_u32(p + 4)
		p += 8
	for i in n_lines:
		column_at[b.decode_u32(p)] = b.decode_u32(p + 4)
		p += 8

	var out := PackedStringArray()
	var line := PackedStringArray()
	var indent := 0
	var prev_type := -1
	for t in n_tokens:
		if t > 0 and line_at.has(t):
			out.append("\t".repeat(indent) + " ".join(line))
			line = PackedStringArray()
			indent = int(column_at.get(t, 1)) - 1
			prev_type = -1
		var word := b.decode_u32(p)
		var type: int
		var index := 0
		if b[p] & 0x80:
			type = word & 0x7f
			index = word >> 8
			p += 8
		else:
			type = b[p] & 0x7f
			p += 5
		if type < 0 or type >= TK_MAX:
			error = "unknown token type %d" % type
			return ""
		var text: String
		match type:
			IDENTIFIER, ANNOTATION:
				text = ids[index]
			LITERAL, ERROR:
				text = literal(consts[index])
			_:
				text = TEXT[type]
		# Glue "$Node", "%Node", "a.b" together; elsewhere one space is always valid GDScript.
		var glue := prev_type == DOLLAR or type == PERIOD or prev_type == PERIOD \
			or (prev_type == PERCENT and line.size() == 1)
		if glue and not line.is_empty():
			line[line.size() - 1] += text
		else:
			line.append(text)
		prev_type = type
	if not line.is_empty():
		out.append("\t".repeat(indent) + " ".join(line))
	return "\n".join(out) + "\n"


## A constant written back as GDScript.
static func literal(v: Variant) -> String:
	match typeof(v):
		TYPE_NIL:
			return "null"
		TYPE_BOOL:
			return "true" if v else "false"
		TYPE_INT:
			return str(v)
		TYPE_FLOAT:
			var s := var_to_str(v)
			if not ("." in s or "e" in s or "inf" in s or "nan" in s):
				s += ".0"
			return s
		TYPE_STRING:
			return quote(v)
		TYPE_STRING_NAME:
			return "&" + quote(String(v))
		TYPE_NODE_PATH:
			return "^" + quote(String(v))
		_:
			return var_to_str(v)


static func quote(s: String) -> String:
	return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\r", "\\r") \
		.replace("\t", "\\t") + "\""
