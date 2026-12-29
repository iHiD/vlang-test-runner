# Exercism V Test Runner

The Docker image to automatically run tests on V solutions submitted to [Exercism].

## Contributing

We 💙 our community, but **this repository does not accept unsolicited pull requests at this time**.

Please read this [community blog post][guidelines] for details.

## Run the test runner

To run the tests of an arbitrary exercise, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run.sh <exercise-slug> <solution-dir> <output-dir>`

Once the test runner has finished, its results will be written to `<output-dir>/results.json`.

## Run the test runner on an exercise using Docker

_This script is provided for testing purposes, as it mimics how test runners run in Exercism's production environment._

To run the tests of an arbitrary exercise using the Docker image, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run-in-docker.sh <exercise-slug> <solution-dir> <output-dir>`

Once the test runner has finished, its results will be written to `<output-dir>/results.json`.

## Run the tests

To run the tests to verify the behavior of the test runner, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run-tests.sh`

These are [golden tests][golden]. Each test is a directory under `tests/` holding an exercise for the runner to run, plus an `expected_results.json` holding the results that run is expected to produce. `bin/run-tests.sh` runs the test runner over every directory in `tests/`, normalises the `results.json` it writes alongside — stripping elapsed times, line and byte counts, and the build's temporary session path, so the output is stable between runs — and then diffs it against `expected_results.json`.

When a change alters the expected output, regenerate the golden file: run the tests, then copy `tests/<test-name>/results.json` over `tests/<test-name>/expected_results.json` and commit that. The generated `results.json` is ignored by git; `expected_results.json` is the file that is tracked.

The expected results embed V's own output, including its compiler diagnostics and the test names it prints, so they are tied to the V release the image pins. Bumping `release_tag` in the `Dockerfile` means re-running the tests and regenerating the `expected_results.json` that change.

## Run the tests using Docker

_This script is provided for testing purposes, as it mimics how test runners run in Exercism's production environment._

To run the tests to verify the behavior of the test runner using the Docker image, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run-tests-in-docker.sh`

This runs the same tests, against the same `expected_results.json` files, but through the Docker image that mirrors the production environment. This is what CI runs.

## Run a program

A caller that runs one program several times builds it once, so building and running are two scripts.

`./bin/build-program.sh <program-dir>` builds the V code in that folder, along with the modules in the folder that it imports, and leaves the program in the folder as `.build/program`.
Its error output and exit code are the compiler's, so a program that doesn't compile gives an exit code other than 0.
If the folder has `preprocess/preprocess.v`, the script compiles it, runs it over a copy of the code in `.build/src`, and builds the program again from the copy.
A library uses that to add the line number to each call, because V gives a function no way to learn the line it was called from.

`./bin/run-program.sh <program-dir>` runs that program once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script.
The program inherits them, and its library uses them to send each call to the caller and read the reply.
The program's output, error output and exit code are its own.

`bin/build-program.sh` and `bin/run-program.sh` each start by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `programs.stdout`, `programs.executed_lines`, `programs.stdout_per_line` and `programs.structured_errors`, separated by tabs.
`bin/run-program.sh` leaves `programs.executed_lines` and `programs.stdout_per_line` out if the program was built without the line tracer.

`./bin/run-tests-in-docker.sh` also runs `bin/run-program-tests.sh`, which builds and runs the programs in `program-tests/` with a stand-in for the caller.

### The line tracer

`bin/build-program.sh` builds the code as it was written first, so its errors and warnings describe the student's code.
It then builds a traced copy of `main.v` in `.build/src`, and leaves that one as `.build/program`.
`trace/rewrite.v` writes the copy with V's own parser.
It puts `$dbg` in front of each statement in a function, on the same line, so no line moves.
V compiles each `$dbg` into a call to its `v.debug` module, with the line and the value of every variable in scope as text.
The build puts `trace/modules` first on V's module path, so the runner's own `v.debug` module gets those calls in place of V's debugger.
It sends `@line_started` for each statement, and `@variable_changed` for each variable that changed since the last statement in the same function.
A function's parameters are sent on its first line, and a loop's line is sent each time the loop goes round, with the loop's variables.
After 10,000 lines it sends `@lines_stopped`, and the program carries on untraced.

If the copy doesn't compile, the build tries once more with nothing added on the lines of the errors.
If that fails too, the program runs untraced.
The Dockerfile builds the rewriter as `trace/bin/rewrite`, and outside the image the build compiles it the first time.

Each `print` and `println` goes to the calls pipe as `@stdout_written`, in place of stdout, with the line of `main.v` that is running.
After a call returns, that is the caller's line again, so the print in `println(greet())` gets its own line.
Prints after the line limit have no line.
For this, the traced build compiles against a copy of V's `builtin` module in `.build/modules`, changed by `trace/patches/stdout.patch`.
Writes that bypass those two functions, such as `C.printf`, reach stdout with no line.

If the build fails, `tools/compile-errors.v` reads V's output, and the build sends one `@error_raised` for each error, with the line, `file`, `start_column`, `end_line` and `end_column` from V's `~~~` underline, and `raw`.
If `v -check-syntax` also fails, the kind is `syntax` and only the first error is sent, because the parser's later errors follow from it.
Otherwise each error is of the kind `compile`, and an error with no line in V's output, such as one from the C compiler, holds the whole output.

In the traced build, a panic or a segmentation fault sends `@error_raised` of the kind `runtime`, with the line that is running and V's message, then one `@error_frame_added` for each call of a function in `main.v`, innermost first.
V's errors have no type.
For this, the traced build compiles against a copy of V's `builtin` module in `.build/modules`, changed by `trace/patches/errors.patch`, so `panic` calls the tracer first.
The tracer handles segmentation faults itself, because V doesn't install its own handler when it compiles with TinyCC.

When V's C compiler fails, V sends a bug report with the nearby code to bugs.vlang.io.
The Dockerfile, `bin/run.sh` and `bin/build-program.sh` set `V_C_ERROR_BUG_REPORT_DISABLED=1`, so the student's code stays on the machine.

[golden]: https://ro-che.info/articles/2017-12-04-golden-tests
[exercism]: https://exercism.io
