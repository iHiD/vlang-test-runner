// V gives a function no way to learn the line it was called from.
// So the test runner's build compiles this file and runs it over a copy of the program, as
//   preprocess <folder that holds the copy>
// Each of a world's functions has a twin that takes the line, such as move_at(line),
// and this rewrites maze.move() on line 7 into maze.move_at(7). Every line keeps its number.
module main

import os
import v.pref
import v.scanner
import v.token

struct Insert {
	pos  int
	text string
}

fn main() {
	folder := os.args[1] or {
		eprintln('usage: preprocess path/to/copy/of/program/')
		exit(1)
	}
	twins := read_twins(folder)
	for file in os.ls(folder) or { [] } {
		path := os.join_path(folder, file)
		if file.ends_with('.v') && os.is_file(path) {
			rewrite(path, twins)
		}
	}
}

// read_twins finds the functions with a twin in each module that is a folder next to the program.
fn read_twins(folder string) map[string][]string {
	mut twins := map[string][]string{}
	for mod in os.ls(folder) or { [] } {
		dir := os.join_path(folder, mod)
		if !os.is_dir(dir) {
			continue
		}
		for file in os.ls(dir) or { [] } {
			if !file.ends_with('.v') {
				continue
			}
			tokens := scan(os.join_path(dir, file))
			for i in 1 .. tokens.len {
				if tokens[i - 1].kind == .key_fn && tokens[i].kind == .name
					&& tokens[i].lit.ends_with('_at') {
					twins[mod] << tokens[i].lit.all_before_last('_at')
				}
			}
		}
	}
	return twins
}

fn scan(path string) []token.Token {
	mut tokens := []token.Token{}
	mut source := scanner.new_scanner_file(path, 0, .skip_comments, pref.new_preferences()) or {
		return tokens
	}
	for {
		tok := source.scan()
		if tok.kind == .eof {
			break
		}
		tokens << tok
	}
	return tokens
}

fn rewrite(path string, twins map[string][]string) {
	tokens := scan(path)
	// The name a module has in this file, and the functions the file imports by name.
	mut modules := map[string]string{}
	mut imported := map[string]string{}
	mut inserts := []Insert{}

	for i := 0; i < tokens.len; i++ {
		tok := tokens[i]
		if tok.kind == .key_import && kind(tokens, i + 1) == .name
			&& tokens[i + 1].lit in twins {
			mod := tokens[i + 1].lit
			mut name := mod
			i++
			if kind(tokens, i + 1) == .key_as && kind(tokens, i + 2) == .name {
				name = tokens[i + 2].lit
				i += 2
			}
			modules[name] = mod
			if kind(tokens, i + 1) == .lcbr {
				for i += 2; i < tokens.len && tokens[i].kind != .rcbr; i++ {
					if tokens[i].kind == .name && tokens[i].lit in twins[mod] {
						imported[tokens[i].lit] = name
					}
				}
			}
			continue
		}
		if tok.kind != .name || kind(tokens, i - 1) == .dot {
			continue
		}
		// maze.move( becomes maze.move_at(7, and move( after "import maze { move }" becomes maze.move_at(7.
		mut function := -1
		mut prefix := ''
		if tok.lit in modules && kind(tokens, i + 1) == .dot && kind(tokens, i + 2) == .name
			&& tokens[i + 2].lit in twins[modules[tok.lit]] {
			function = i + 2
		} else if tok.lit in imported && kind(tokens, i - 1) != .key_fn {
			function = i
			prefix = imported[tok.lit] + '.'
		}
		if function < 0 || kind(tokens, function + 1) != .lpar {
			continue
		}
		name := tokens[function]
		open := tokens[function + 1]
		separator := if kind(tokens, function + 2) == .rpar { '' } else { ', ' }
		if prefix != '' {
			inserts << Insert{name.pos, prefix}
		}
		inserts << Insert{name.pos + name.len, '_at'}
		inserts << Insert{open.pos + open.len, '${name.line_nr}${separator}'}
		i = function + 1
	}

	if inserts.len == 0 {
		return
	}
	code := os.read_file(path) or { return }
	mut rewritten := ''
	mut copied := 0
	for insert in inserts {
		rewritten += code[copied..insert.pos] + insert.text
		copied = insert.pos
	}
	os.write_file(path, rewritten + code[copied..]) or {
		eprintln('preprocess: ${err}')
		exit(1)
	}
}

fn kind(tokens []token.Token, i int) token.Kind {
	return if i >= 0 && i < tokens.len { tokens[i].kind } else { token.Kind.eof }
}
