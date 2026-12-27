import maze

fn main() {
	maze.move()
	maze.turn_left()
	if maze.can_move() {
		maze.move()
	}
	println('Finished')
}
