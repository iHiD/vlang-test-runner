// compile-errors <syntax|compile> < compiler-output
//
// Reads what `v` printed for a build that failed, and prints one @error_raised
// event for each error, for the calls pipe. Each error in V's output starts
//   main.v:3:10: error: undefined ident: `stpes`
// and is followed by the lines around it, with a line of ~ under the code it is about.
// For syntax errors only the first is sent, because the parser's later errors follow from it.
// Warnings are left out. If the output has no error in that form, such as an
// error from the C compiler, one error with no line holds the whole output.
module main

import os

struct CompileError {
mut:
	file    string
	line    int
	column  int
	message string
	width   int
	raw     []string
}

fn main() {
	kind := os.args[1] or { 'compile' }
	text := os.get_raw_lines_joined()
	output := text.trim_right('\n').split('\n')
	mut found := []CompileError{}
	mut current := ?CompileError(none)
	for line in output {
		if h := parse_header(line) {
			if c := current {
				found << c
			}
			current = if h.warning { none } else { h.error }
			continue
		}
		if mut c := current {
			if line.starts_with(' ') && line.contains('|') {
				c.raw << line
				code := line.all_after('|')
				if code.trim_space().starts_with('~') {
					c.width = code.count('~')
				}
				current = c
				continue
			}
			found << c
			current = none
		}
	}
	if c := current {
		found << c
	}
	if found.len == 0 {
		errors := output.filter(it.contains('error'))
		message := if errors.len > 0 { errors[0] } else { output[0] }
		println('@error_raised\tcompile\t\t\t${escape(message.trim_space())}\traw\t${escape(text.trim_right('\n'))}')
		return
	}
	if kind == 'syntax' {
		found = found[..1].clone()
	}
	for c in found {
		// Only the student's file gets a line, because the engine marks that line in main.v.
		line := if c.file == 'main.v' { c.line.str() } else { '' }
		mut event := '@error_raised\t${kind}\t${line}\t\t${escape(c.message)}'
		event += '\tfile\t${escape(c.file)}\tstart_column\t${c.column}'
		if c.width > 1 {
			event += '\tend_line\t${c.line}\tend_column\t${c.column + c.width}'
		}
		event += '\traw\t${escape(c.raw.join('\n'))}'
		println(event)
	}
}

struct Header {
	error   CompileError
	warning bool
}

// parse_header reads a line such as `main.v:3:10: error: message`.
fn parse_header(line string) ?Header {
	for marker in [': error: ', ': warning: '] {
		at := line.index(marker) or { continue }
		parts := line[..at].split(':')
		if parts.len < 3 || !is_number(parts[parts.len - 1]) || !is_number(parts[parts.len - 2]) {
			continue
		}
		return Header{
			error:   CompileError{
				file:    parts[..parts.len - 2].join(':').trim_string_left('./')
				line:    parts[parts.len - 2].int()
				column:  parts[parts.len - 1].int()
				message: line[at + marker.len..]
				raw:     [line]
			}
			warning: marker == ': warning: '
		}
	}
	return none
}

fn is_number(s string) bool {
	return s.len > 0 && s.bytes().all(it.is_digit())
}

// escape writes a tab, a new line, a carriage return and a backslash as \t, \n, \r and \\.
fn escape(s string) string {
	return s.replace('\\', '\\\\').replace('\t', '\\t').replace('\n', '\\n').replace('\r', '\\r')
}
