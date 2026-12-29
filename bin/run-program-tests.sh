#!/usr/bin/env sh

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# $1: program folder
build_program() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Builds a program as build_program does, with the build's events going to a file.
# $1: program folder
build_program_with_events() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    INTEROP_CALLS="${work_dir}/build-events" bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            printf '%s\n' "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The caller may still be reading what the program sent. It stops when the pipe closes,
    # or never, if the program didn't open the replies pipe.
    tries=0
    while kill -0 "${caller}" 2> /dev/null && [ ${tries} -lt 50 ]; do
        sleep 0.1
        tries=$((tries + 1))
    done
    kill "${caller}" 2> /dev/null
    wait "${caller}" 2> /dev/null
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they built the program again.
rm "${work_dir}/program/main.v"

echo "maze: comparing the calls to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout programs.executed_lines programs.stdout_per_line programs.structured_errors,program_started 0,@line_started 4,move 4,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout programs.executed_lines programs.stdout_per_line programs.structured_errors,program_started 0,@line_started 4,move 4,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "variables: each line and the variables it changes"
build_program program-tests/variables
check "variables: build exit code" "${build_exit_code}" 0
check "variables: build output" "$(cat "${work_dir}/build-output")" ""
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/variables/expected_calls.txt || exit_code=1
check "variables: exit code" "${program_exit_code}" 0
check "variables: output" "$(cat "${work_dir}/output")" ""

echo "many-lines: the program stops reporting lines after 10,000 and carries on"
build_program program-tests/many-lines
check "many-lines: build exit code" "${build_exit_code}" 0
run_program 'ok\ttrue'
check "many-lines: lines" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "many-lines: stopped" "$(grep '^@lines_stopped' "${work_dir}/received" | tr '\t' ' ')" "@lines_stopped 6"
check "many-lines: last call" "$(tail -n 2 "${work_dir}/received" | head -n 1 | tr '\t' ' ')" "move 8"
check "many-lines: print with no line" "$(tail -n 1 "${work_dir}/received")" "$(printf '@stdout_written\t\t299995\\n')"

echo "prints: each print goes to the pipe with its line"
build_program program-tests/prints
check "prints: build exit code" "${build_exit_code}" 0
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/prints/expected_calls.txt || exit_code=1
check "prints: output" "$(cat "${work_dir}/output")" ""

echo "panics: a runtime error goes to the pipe with its line and its stack"
build_program program-tests/panics
check "panics: build exit code" "${build_exit_code}" 0
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/panics/expected_calls.txt || exit_code=1
check "panics: exit code" "${program_exit_code}" 1

echo "crashes: a segmentation fault goes to the pipe with its line"
build_program program-tests/crashes
check "crashes: build exit code" "${build_exit_code}" 0
run_program 'ok\ttrue'
check "crashes: error" "$(grep '^@error' "${work_dir}/received" | tr '\n\t' ', ')" "@error_raised runtime 11  segmentation fault,@error_frame_added 11 main.v main,"
check "crashes: exit code" "${program_exit_code}" 139

echo "does-not-compile: the compiler's error and exit code come back from the build"
build_program_with_events program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q -F "main.v:3:10: error:" "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no compile error for line 3"
    cat "${work_dir}/build-output"
    exit_code=1
}
check "does-not-compile: first error" "$(sed -n 2p "${work_dir}/build-events" | cut -f 1-13)" \
    "$(printf '@error_raised\tcompile\t3\t\tundefined ident: `stpes`\tfile\tmain.v\tstart_column\t10\tend_line\t3\tend_column\t15')"
check "does-not-compile: errors" "$(grep -c '^@error_raised' "${work_dir}/build-events")" 2

echo "syntax-error: a syntax error comes back from the build as one error"
build_program_with_events program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
check "syntax-error: errors" "$(grep '^@error_raised' "${work_dir}/build-events" | cut -f 1-5)" \
    "$(printf '@error_raised\tsyntax\t5\t\tunexpected token `}`, expecting `:`')"

echo "does-not-compile: a program that wasn't built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
grep -q "Run bin/build-program.sh first" "${work_dir}/output" || {
    echo "does-not-compile: the output doesn't say that the program wasn't built"
    exit_code=1
}

rm -r "${work_dir}"
exit ${exit_code}
