import maze

fn pick(items []int, i int) int {
	return items[i]
}

fn main() {
	maze.move()
	items := [1, 2, 3]
	println(pick(items, 5))
}
