module debug

struct Errors {
mut:
	sent bool
}

// V allows no global variables in a module without a flag, so this lives behind a constant pointer.
const errors = &Errors{}

fn C.signal(signal int, handler voidptr) voidptr

// V runs init before main. TinyCC defines no __STDC_HOSTED__, so V's own
// handler for segmentation faults isn't installed, and TinyCC's backtrace
// handler names the wrong function. This handler reports the fault instead.
fn init() {
	C.signal(11, segmentation_fault)
}

fn segmentation_fault(signal int) {
	worlds_panic(c'segmentation fault', 18, 0, c'', 0)
	C.fprintf(C.stderr, c'signal %d: segmentation fault\n', signal)
	C.exit(128 + signal)
}

// worlds_panic runs before V prints a panic or a segmentation fault, from the
// copy of V's builtin module that trace/patches/errors.patch changes. It sends
// @error_raised with the line of main.v that is running, then one
// @error_frame_added for each call of a function in main.v, innermost first.
// For a panic() in main.v, V gives the panic's own line, which this uses.
@[export: 'worlds_panic'; markused]
pub fn worlds_panic(text &u8, len int, line int, file &u8, file_len int) {
	mut state := unsafe { errors }
	mut d := &g_debugger
	if state.sent || !d.connected() {
		return
	}
	state.sent = true
	message := unsafe { text.vstring_with_len(len) }
	file_name := unsafe { file.vstring_with_len(file_len) }
	// Once the line limit is reached, the tracer's lines are out of date, so frames carry none.
	mut lines := []string{}
	for f in d.frames {
		lines << if d.stopped || !f.seen { '' } else { f.line.str() }
	}
	if line > 0 && (file_name == 'main.v' || file_name.ends_with('/main.v')) {
		if lines.len > 0 {
			lines[lines.len - 1] = line.str()
		} else {
			lines << line.str()
		}
	}
	error_line := if lines.len > 0 { lines.last() } else { '' }
	d.send('@error_raised\truntime\t${error_line}\t\t${escape(message)}')
	for i := d.frames.len - 1; i >= 0; i-- {
		d.send('@error_frame_added\t${lines[i]}\tmain.v\t${escape(d.frames[i].name)}')
	}
}
