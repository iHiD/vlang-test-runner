// rewrite <main.v> [line...]
//
// Prints a copy of main.v that reports each statement as it runs, for the
// tracer in trace/modules/v/debug. Each statement inside a function gets
//   if C.worlds_at(0, 0, c'') { $dbg }
// in front of it, on the same line, so no line moves. V's $dbg collects every
// variable in scope, with its type and its value as text, and calls the tracer.
// Each function also tells the tracer when it starts and returns, the body of
// each loop reports the loop's line each time round, and a function with no
// return value reports the changes its last line made before it returns.
//
// Any lines given after the file get no inserted code. The build passes the
// lines of the errors from a traced copy that didn't compile, and tries again.
module main

import os
import v.ast
import v.ast.walker
import v.parser
import v.pref
import v.scanner
import v.token

struct Insert {
	pos  int
	line int
	text string
}

// A function's body runs from its first statement to its closing brace.
// If a function's first line is skipped, all its code stays out, so its start and return always come in pairs.
struct Function {
	start      int
	end        int
	entry_line int
}

struct Rewriter {
	src    string
	tokens []token.Token
mut:
	// The index in tokens of the token at each byte position.
	at        map[int]int
	functions []Function
	inserts   []Insert
}

fn main() {
	if os.args.len < 2 {
		eprintln('usage: rewrite path/to/main.v [line...]')
		exit(1)
	}
	path := os.args[1]
	skip := os.args[2..].map(it.int())
	src := os.read_file(path) or {
		eprintln('rewrite: ${err}')
		exit(1)
	}
	prefs := pref.new_preferences()
	mut table := ast.new_table()
	file := parser.parse_file(path, mut table, .skip_comments, prefs)
	if file.errors.len > 0 {
		eprintln('rewrite: ${path} does not parse')
		exit(1)
	}
	mut r := &Rewriter{
		src:    src
		tokens: scan(path, prefs)
	}
	for i, tok in r.tokens {
		r.at[tok.pos] = i
	}
	walker.inspect(file, r, visit)

	mut inserts := []Insert{}
	for ins in r.inserts {
		if ins.line in skip || r.owner(ins.pos).entry_line in skip {
			continue
		}
		inserts << ins
	}
	// Later positions first, so each insert leaves the earlier positions alone.
	// At the same position, the function's start goes before its first statement.
	inserts.sort_with_compare(fn (a &Insert, b &Insert) int {
		if a.pos != b.pos {
			return if a.pos > b.pos { -1 } else { 1 }
		}
		a_entry := a.text.starts_with('C.worlds_enter')
		b_entry := b.text.starts_with('C.worlds_enter')
		if a_entry == b_entry {
			return 0
		}
		return if a_entry { 1 } else { -1 }
	})
	mut out := src
	for ins in inserts {
		out = out[..ins.pos] + ins.text + out[ins.pos..]
	}
	if !out.ends_with('\n') {
		out += '\n'
	}
	out += 'fn C.worlds_enter(name &char)\n'
	out += 'fn C.worlds_leave()\n'
	out += 'fn C.worlds_at(kind int, line int, names &char) bool\n'
	print(out)
}

fn scan(path string, prefs &pref.Preferences) []token.Token {
	mut tokens := []token.Token{}
	mut s := scanner.new_scanner_file(path, 0, .skip_comments, prefs) or { return tokens }
	for {
		tok := s.scan()
		if tok.kind == .eof {
			break
		}
		tokens << tok
	}
	return tokens
}

fn visit(node &ast.Node, data voidptr) bool {
	mut r := unsafe { &Rewriter(data) }
	match node {
		ast.Stmt {
			match node {
				ast.FnDecl {
					if !node.no_body {
						r.function(if node.is_anon { 'fn' } else { node.name.all_after_last('.') }, node.stmts,
							node.return_type)
					}
				}
				ast.ForStmt {
					r.loop(node.pos.line_nr + 1, node.stmts, [])
				}
				ast.ForInStmt {
					mut names := []string{}
					if node.key_var != '' && node.key_var != '_' {
						names << node.key_var
					}
					if node.val_var != '' && node.val_var != '_' {
						names << node.val_var
					}
					r.loop(node.pos.line_nr + 1, node.stmts, names)
				}
				ast.ForCStmt {
					mut names := []string{}
					if node.init is ast.AssignStmt {
						for left in node.init.left {
							if left is ast.Ident {
								names << left.name
							}
						}
					}
					r.loop(node.pos.line_nr + 1, node.stmts, names)
				}
				ast.Block {
					r.statements(node.stmts)
				}
				ast.DeferStmt {
					r.statements(node.stmts)
				}
				else {}
			}
		}
		ast.Expr {
			match node {
				ast.IfExpr {
					if !node.is_comptime {
						for b in node.branches {
							r.statements(b.stmts)
						}
					}
				}
				ast.MatchExpr {
					for b in node.branches {
						r.statements(b.stmts)
					}
				}
				ast.OrExpr {
					r.statements(node.stmts)
				}
				ast.LockExpr {
					r.statements(node.stmts)
				}
				else {}
			}
		}
		else {}
	}
	return true
}

// function records a function's start, its statements and, if it returns no
// value, a report of its last line's changes before its closing brace.
fn (mut r Rewriter) function(name string, stmts []ast.Stmt, return_type ast.Type) {
	if stmts.len == 0 {
		return
	}
	first := r.tokens[r.start(stmts[0])]
	close := r.closing(r.start(stmts.last()))
	r.functions << Function{
		start:      first.pos
		end:        if c := close { r.tokens[c].pos } else { r.src.len }
		entry_line: first.line_nr
	}
	r.inserts << Insert{first.pos, first.line_nr, "C.worlds_enter(c'${name}'); defer { C.worlds_leave() }; "}
	r.statements(stmts)
	if return_type == ast.void_type && stmts.last() !is ast.Return {
		if c := close {
			r.inserts << Insert{r.tokens[c].pos, r.tokens[c].line_nr, "if C.worlds_at(1, 0, c'') { \$dbg } "}
		}
	}
}

// loop makes the loop's body report the loop's line each time round, with the loop's variables.
fn (mut r Rewriter) loop(line int, stmts []ast.Stmt, names []string) {
	r.statements(stmts)
	if stmts.len == 0 {
		return
	}
	first := r.start(stmts[0])
	if first > 0 && r.tokens[first - 1].kind == .lcbr {
		open := r.tokens[first - 1]
		r.inserts << Insert{open.pos + open.len, open.line_nr, " if C.worlds_at(2, ${line}, c'${names.join(',')}') { \$dbg }"}
	}
}

fn (mut r Rewriter) statements(stmts []ast.Stmt) {
	for s in stmts {
		if s is ast.SemicolonStmt || s is ast.EmptyStmt || s is ast.NodeError {
			continue
		}
		i := r.start(s)
		r.inserts << Insert{r.tokens[i].pos, r.tokens[i].line_nr, "if C.worlds_at(0, 0, c'') { \$dbg }; "}
	}
}

// owner finds the innermost function that holds a position.
fn (r &Rewriter) owner(pos int) Function {
	mut found := Function{
		entry_line: -1
	}
	for f in r.functions {
		if f.start <= pos && pos <= f.end && (found.entry_line < 0 || f.start >= found.start) {
			found = f
		}
	}
	return found
}

// start finds the index of a statement's first token. V's tree puts some
// statements at a later token, such as the := of an assignment or the name of
// a method in a call, so this walks back to the token after the last {, ( , [
// or ; that isn't closed again, or to the start of the line.
fn (r &Rewriter) start(s ast.Stmt) int {
	mut i := r.at[s.pos.pos] or { r.before(s.pos.pos) }
	mut depth := 0
	for i > 0 {
		prev := r.tokens[i - 1]
		cur := r.tokens[i]
		if depth == 0 {
			if prev.kind in [.lcbr, .lpar, .lsbr, .semicolon] {
				break
			}
			if prev.line_nr != cur.line_nr && cur.kind != .dot {
				break
			}
		}
		match prev.kind {
			.rpar, .rsbr, .rcbr { depth++ }
			.lpar, .lsbr, .lcbr { depth-- }
			else {}
		}
		i--
	}
	return i
}

fn (r &Rewriter) before(pos int) int {
	mut i := 0
	for i + 1 < r.tokens.len && r.tokens[i + 1].pos <= pos {
		i++
	}
	return i
}

// closing finds the } that closes the block holding the token at index i.
fn (r &Rewriter) closing(i int) ?int {
	mut depth := 0
	for j in i .. r.tokens.len {
		match r.tokens[j].kind {
			.lcbr, .lpar, .lsbr {
				depth++
			}
			.rcbr, .rpar, .rsbr {
				if depth == 0 {
					return if r.tokens[j].kind == .rcbr { j } else { none }
				}
				depth--
			}
			else {}
		}
	}
	return none
}
