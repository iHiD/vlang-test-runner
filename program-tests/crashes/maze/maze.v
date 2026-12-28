module maze

import interop

// Each function has a twin that ends in "_at" and takes the line of the call.
// The build writes the twin in place of each call in the program, so every call carries its line.

pub fn move() {
	move_at(0)
}

pub fn move_at(line int) {
	interop.exec('move', line)
}

pub fn turn_left() {
	turn_left_at(0)
}

pub fn turn_left_at(line int) {
	interop.exec('turn_left', line)
}

pub fn can_move() bool {
	return can_move_at(0)
}

pub fn can_move_at(line int) bool {
	return interop.exec('can_move', line) == 'true'
}
