module debug

// worlds_stdout receives each print and println, from the copy of V's builtin
// module that trace/patches/stdout.patch changes. It sends the text to the
// calls pipe with the line of main.v that is running, and says whether it did,
// so a program run with no pipe still prints to stdout.
// After a function returns, the line is the caller's again, so the print in
// println(greet()) gets its own line.
@[export: 'worlds_stdout'; markused]
pub fn worlds_stdout(text &u8, len int, newline bool) bool {
	mut d := &g_debugger
	if !d.connected() {
		return false
	}
	mut s := unsafe { text.vstring_with_len(len) }
	if newline {
		s += '\n'
	}
	// Once the line limit is reached, the lines are out of date, so prints carry none.
	mut line := ''
	if !d.stopped && d.frames.len > 0 && d.frames.last().seen {
		line = d.frames.last().line.str()
	}
	d.send('@stdout_written\t${line}\t${escape(s)}')
	return true
}
