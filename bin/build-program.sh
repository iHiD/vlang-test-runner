#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
#   $1: path to the folder that holds the program, with main.v as its entry file

# Output:
# The compiler's errors and warnings on the error output, and its exit code.
# The built program is left in the folder, as .build/program.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

# V sends a bug report holding nearby code to bugs.vlang.io when the C compiler fails on its output.
# This keeps the student's code on this machine.
export V_C_ERROR_BUG_REPORT_DISABLED=1

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\tprograms.stdout\n' > "${INTEROP_CALLS}"
fi

program_dir=$(realpath "${1%/}") || exit 1
build_dir="${program_dir}/.build"
source_dir="${build_dir}/src"

# Prints the compiler's output on the error output, with the names of the files
# as they are in the program's folder, and without V's colour codes.
print_output() {
    if [ -n "${output}" ]; then
        printf '%s\n' "${output}" |
            sed -e "s#${source_dir}/##g" -e "s#${program_dir}/##g" -e 's/\x1b\[[0-9;]*m//g' >&2
    fi
}

cd "${program_dir}" || exit 1
rm -rf "${build_dir}"
mkdir -p "${source_dir}" || exit 1

# -g keeps the line numbers, so a panic names the line it came from.
output=$(v -g -o "${build_dir}/program" . 2>&1)
exit_code=$?
print_output
if [ ${exit_code} -ne 0 ]; then
    exit ${exit_code}
fi

# V gives a function no way to learn the line it was called from.
# A library that needs the line can put preprocess/preprocess.v in the folder.
# It gets the path of a copy of the code and changes the copy, and the program
# is built again from the copy. The first build was of the code as it was
# written, so its errors and warnings are the ones that were printed.
if [ -f "${program_dir}/preprocess/preprocess.v" ]; then
    cp -r "${program_dir}"/* "${source_dir}/" || exit 1
    cd "${source_dir}" || exit 1
    output=$(v -w -o "${build_dir}/preprocess" "${program_dir}/preprocess/preprocess.v" 2>&1 &&
        "${build_dir}/preprocess" "${source_dir}" 2>&1 &&
        v -g -w -o "${build_dir}/program" . 2>&1)
    exit_code=$?
    if [ ${exit_code} -ne 0 ]; then
        print_output
    fi
fi

exit ${exit_code}
