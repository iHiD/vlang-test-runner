// The runner's traced build puts this folder first on V's module path, so
// this module replaces V's own v.debug. V compiles each `$dbg` into a call to
// Debugger.interact, with the line and every variable in scope, each with its
// type and its value as text. Here, interact sends the line and the variables
// that changed to the calls pipe, in place of opening V's debugger.
// trace/rewrite.v puts the `$dbg` statements and the calls below into the copy of main.v.
@[has_globals]
module debug

const line_limit = 10000

const value_limit = 200

@[markused]
__global g_debugger = Debugger{}

// Frame is one call of a function in main.v.
struct Frame {
mut:
	name string
	// The line that is running, and the values that each variable had when it started.
	line   int
	values map[string]string
	seen   bool
}

@[heap]
struct Debugger {
mut:
	out     &C.FILE = unsafe { nil }
	opened  bool
	frames  []Frame
	lines   int
	stopped bool
	// What the next interact reports, set by worlds_at.
	kind       int
	head_line  int
	head_names []string
}

// DebugContextVar and DebugContextInfo have the fields that V's generated code fills in.
pub struct DebugContextVar {
	name  string
	typ   string
	value string
}

pub struct DebugContextInfo {
	is_anon           bool
	is_generic        bool
	is_method         bool
	receiver_typ_name string
	line              int
	file              string
	mod               string
	fn_name           string
	scope             map[string]DebugContextVar
}

// V leaves out library functions that nothing calls, and it doesn't count
// the calls in the code that `$dbg` writes. These keep the ones that code needs.
@[markused]
fn keep_for_dbg() string {
	return 'x'.repeat(2)
}

// worlds_enter runs as a function in main.v starts.
@[export: 'worlds_enter'; markused]
pub fn worlds_enter(name &char) {
	g_debugger.frames << Frame{
		name: unsafe { cstring_to_vstring(name) }
	}
}

// worlds_leave runs as a function in main.v returns.
@[export: 'worlds_leave'; markused]
pub fn worlds_leave() {
	if g_debugger.frames.len > 0 {
		g_debugger.frames.delete_last()
	}
}

// worlds_at runs before each `$dbg`, which runs only if this returns true.
// kind 0 is a statement, which starts a line.
// kind 1 is the end of a function that returns no value, which reports the last line's changes.
// kind 2 is the top of a loop's body, which starts the loop's line again, with the loop's variables in names.
@[export: 'worlds_at'; markused]
pub fn worlds_at(kind int, line int, names &char) bool {
	if g_debugger.stopped || g_debugger.frames.len == 0 {
		return false
	}
	g_debugger.kind = kind
	if kind == 2 {
		g_debugger.head_line = line
		text := unsafe { cstring_to_vstring(names) }
		g_debugger.head_names = if text == '' { []string{} } else { text.split(',') }
	}
	return true
}

@[markused]
pub fn (mut d Debugger) interact(info DebugContextInfo) ! {
	if d.frames.len == 0 {
		return
	}
	kind := d.kind
	d.kind = 0
	values := shown_values(info.scope)
	mut f := &d.frames[d.frames.len - 1]
	match kind {
		1 {
			d.changes(f.line, f.values, values, []string{}, false)
		}
		2 {
			line := d.head_line
			if f.line == line || !f.seen {
				d.changes(line, f.values, values, []string{}, false)
			} else {
				d.changes(f.line, f.values, values, d.head_names, false)
				if !d.start(line) {
					return
				}
				d.changes(line, f.values, values, d.head_names, true)
			}
			f.line = line
			f.seen = true
		}
		else {
			line := info.line
			if f.seen {
				d.changes(f.line, f.values, values, []string{}, false)
			}
			if !d.start(line) {
				return
			}
			if !f.seen {
				// A function's parameters are sent on its first line.
				d.changes(line, f.values, values, []string{}, false)
			}
			f.line = line
			f.seen = true
		}
	}
	f.values = values.clone()
}

// start sends @line_started, or @lines_stopped once the limit is reached.
fn (mut d Debugger) start(line int) bool {
	if d.lines >= line_limit {
		d.send('@lines_stopped\t${line}')
		d.stopped = true
		return false
	}
	d.lines++
	d.send('@line_started\t${line}')
	return true
}

// changes sends @variable_changed for each value that is new or different.
// If only is set, it sends the names in names, and otherwise the names that aren't in names.
fn (mut d Debugger) changes(line int, before map[string]string, after map[string]string, names []string, only bool) {
	for name, value in after {
		if (name in names) != only {
			continue
		}
		if old := before[name] {
			if same(old, value) {
				continue
			}
		}
		d.send('@variable_changed\t${line}\t${escape(name)}\t${escape(value)}')
	}
}

// connected opens the calls pipe the first time, and says whether it is open.
fn (mut d Debugger) connected() bool {
	if !d.opened {
		d.opened = true
		path := C.getenv(c'INTEROP_CALLS')
		if path != unsafe { nil } {
			d.out = C.fopen(path, c'w')
		}
	}
	return d.out != unsafe { nil }
}

fn (mut d Debugger) send(event string) {
	if !d.connected() {
		return
	}
	line := event + '\n'
	C.fwrite(line.str, 1, line.len, d.out)
	C.fflush(d.out)
}

// same treats a sum type's value and its smartcast variant as one value, so
// `if s is Cell {` doesn't report s as changed: Shape(Cell{ x: 5 }) and Cell{ x: 5 }.
fn same(a string, b string) bool {
	return a == b || unwrap(a) == b || a == unwrap(b)
}

fn unwrap(v string) string {
	open := v.index_u8(`(`)
	if open <= 0 || !v.ends_with(')') {
		return v
	}
	for c in v[..open] {
		if !(c.is_letter() || c.is_digit() || c == `_` || c == `.`) {
			return v
		}
	}
	return v[open + 1..v.len - 1]
}

// shown_values leaves out names the student didn't write, such as the `err` of an `or` block.
fn shown_values(scope map[string]DebugContextVar) map[string]string {
	mut values := map[string]string{}
	for name, v in scope {
		if name.starts_with('_') || (name == 'err' && v.typ == 'IError') || name == 'it' {
			continue
		}
		values[name] = show(v.typ, v.value)
	}
	return values
}

// show writes a value as V code would: strings in quotes, and an option's value without Option(...).
fn show(typ string, value string) string {
	mut t := typ
	mut v := value
	if t.starts_with('?') && v.starts_with('Option(') && v.ends_with(')') {
		t = t[1..]
		v = v[7..v.len - 1]
		if v == 'none' {
			return v
		}
		if t == 'string' && v.len >= 2 && v.starts_with("'") && v.ends_with("'") {
			v = v[1..v.len - 1]
		}
	}
	// A struct's value spans several lines, which this puts on one: Counter{ n: 1 }.
	if v.contains('\n') && t != 'string' {
		v = v.split('\n').map(it.trim_space()).join(' ')
	}
	if t == 'string' {
		v = "'" + v + "'"
	} else if t == 'rune' {
		v = '`' + v + '`'
	}
	if v.runes().len > value_limit {
		v = v.runes()[..value_limit].string() + '...'
	}
	return v
}

// escape writes a tab, a new line, a carriage return and a backslash as \t, \n, \r and \\.
fn escape(s string) string {
	mut out := []u8{cap: s.len}
	for c in s {
		match c {
			`\t` { out << [u8(`\\`), `t`] }
			`\n` { out << [u8(`\\`), `n`] }
			`\r` { out << [u8(`\\`), `r`] }
			`\\` { out << [u8(`\\`), `\\`] }
			else { out << c }
		}
	}
	return out.bytestr()
}
