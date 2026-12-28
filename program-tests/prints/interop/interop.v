module interop

import os

fn C._exit(code int)

struct Pipes {
mut:
	calls   &C.FILE = unsafe { nil }
	replies &C.FILE = unsafe { nil }
}

// V has no global variables without a compiler flag, so the pipes live behind a constant pointer.
const pipes = &Pipes{}

// exec sends a call with the line of the student's code that made it, and returns the reply's value.
pub fn exec(name string, line int, args ...string) string {
	mut call := '${name}\t${line}'
	for arg in args {
		call += '\t${arg}'
	}
	return send(call)
}

fn send(call string) string {
	C.fputs(&char('${call}\n'.str), pipes.calls)
	C.fflush(pipes.calls)

	buffer := [4096]u8{}
	if C.fgets(&char(&buffer[0]), 4096, pipes.replies) == 0 {
		stop(1)
	}
	reply := unsafe { tos_clone(&buffer[0]) }.trim_right('\n')

	status, value := reply.split_once('\t') or { reply, '' }
	if status == 'done' {
		stop(0)
	}
	if status != 'ok' {
		stop(1)
	}
	return value
}

// _exit runs no defer and no at_exit function, so nothing in the student's code runs after it.
@[noreturn]
fn stop(code int) {
	flush_stdout()
	flush_stderr()
	C._exit(code)
	for {}
}

// V runs a module's init before main, so the program reports that it started even if it never makes a call.
fn init() {
	calls_path := os.getenv('INTEROP_CALLS')
	replies_path := os.getenv('INTEROP_REPLIES')
	mut opened := unsafe { pipes }
	if calls_path != '' {
		opened.calls = C.fopen(&char(calls_path.str), c'w')
	}
	if opened.calls != unsafe { nil } && replies_path != '' {
		opened.replies = C.fopen(&char(replies_path.str), c'r')
	}
	if opened.calls == unsafe { nil } || opened.replies == unsafe { nil } {
		eprintln('INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.')
		C._exit(1)
	}
	send('program_started\t0')
}
