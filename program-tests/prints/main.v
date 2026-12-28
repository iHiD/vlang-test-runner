import maze

fn greet(name string) string {
	println('greeting ${name}')
	return 'hi ${name}'
}

fn main() {
	print('a')
	println(greet('b'))
	maze.move()
	println('tab\there')
}
