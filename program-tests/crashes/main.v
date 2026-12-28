import maze

struct Node {
	next &Node = unsafe { nil }
	v int
}

fn main() {
	maze.move()
	n := &Node{}
	println(n.next.v)
}
