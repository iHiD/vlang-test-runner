#!/usr/bin/env sh

# Synopsis:
# Run the program in a folder once, after bin/build-program.sh has built it.

# Arguments:
#   $1: path to the folder that holds the program, with main.v as its entry file

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

program_dir=$(realpath "${1%/}") || exit 1
program="${program_dir}/.build/program"

# A program built with the line tracer reports its lines.
features="tests.results_per_test\tprograms.stdout"
if [ -f "${program_dir}/.build/traced" ]; then
    features="${features}\tprograms.executed_lines"
fi
# The tracer also sends each print with its line.
if [ -f "${program_dir}/.build/traced" ]; then
    features="${features}\tprograms.stdout_per_line"
fi
# The build sends compile errors, and the tracer sends runtime errors.
features="${features}\tprograms.structured_errors"

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf "@launched\t${features}\n" >&9
fi

if [ ! -x "${program}" ]; then
    echo "The program has not been built. Run bin/build-program.sh first." >&2
    exit 1
fi

cd "${program_dir}" || exit 1
exec "${program}"
