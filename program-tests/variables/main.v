import maze

struct Counter {
mut:
	n int
}

fn (mut c Counter) bump() {
	c.n++
}

fn walk(steps int) int {
	mut walked := 0
	for _ in 0 .. steps {
		maze.move()
		walked++
	}
	return walked
}

fn main() {
	maze.turn_left(); maze.move()
	walked := walk(2)
	mut c := Counter{}
	c.bump()
	name := 'a\tmaze'
	words := ['one', 'two']
	opt := ?int(none)
	println('${walked} ${c.n} ${name} ${words} ${opt}')
}
