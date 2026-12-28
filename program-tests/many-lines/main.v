import maze

fn main() {
	mut total := 0
	for i in 0 .. 100000 {
		total += i % 7
	}
	maze.move()
	println(total)
}
