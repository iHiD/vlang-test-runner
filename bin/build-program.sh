#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
#   $1: path to the folder that holds the program, with main.v as its entry file

# Output:
# The compiler's errors and warnings on the error output, and its exit code.
# The built program is left in the folder, as .build/program.
# If the program was built with the line tracer, .build/traced exists too.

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
    printf '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.stdout_per_line\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "$0")")")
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

# Sends each error in the compiler's output to the calls pipe as @error_raised.
# tools/compile-errors reads the output. If V's parser fails on the code, the errors are syntax errors.
send_errors() {
    if [ -z "${INTEROP_CALLS:-}" ]; then
        return
    fi
    tool="${runner_dir}/tools/bin/compile-errors"
    if [ ! -x "${tool}" ] || [ "${runner_dir}/tools/compile-errors.v" -nt "${tool}" ]; then
        v -o "${tool}" "${runner_dir}/tools/compile-errors.v" > /dev/null 2>&1 || return
    fi
    kind=compile
    if ! v -check-syntax . > /dev/null 2>&1; then
        kind=syntax
    fi
    printf '%s\n' "${output}" | sed -e "s#${program_dir}/##g" -e 's/\x1b\[[0-9;]*m//g' |
        "${tool}" "${kind}" >> "${INTEROP_CALLS}"
}

cd "${program_dir}" || exit 1
rm -rf "${build_dir}"
mkdir -p "${source_dir}" || exit 1

# -g keeps the line numbers, so a panic names the line it came from.
output=$(v -g -o "${build_dir}/program" . 2>&1)
exit_code=$?
print_output
if [ ${exit_code} -ne 0 ]; then
    send_errors
    exit ${exit_code}
fi

# Builds a copy of main.v that reports each line it runs and the variables each
# line changes. trace/rewrite.v writes the copy, keeping every line in place, and
# the build puts trace/modules first on V's module path, so its v.debug module
# receives the reports. If the copy fails to compile, the build tries once more
# with nothing inserted on the lines of the errors. If that fails too, the
# program runs untraced.
build_traced() {
    rewrite="${runner_dir}/trace/bin/rewrite"
    if [ ! -x "${rewrite}" ] || [ "${runner_dir}/trace/rewrite.v" -nt "${rewrite}" ]; then
        v -o "${rewrite}" "${runner_dir}/trace/rewrite.v" > /dev/null 2>&1 || return 1
    fi
    cp main.v "${build_dir}/untraced.v" || return 1
    # Each patch in trace/patches changes a copy of V's builtin module, which goes first on the path.
    modules="${runner_dir}/trace/modules"
    if ls "${runner_dir}"/trace/patches/*.patch > /dev/null 2>&1; then
        vlib="$(dirname "$(realpath "$(command -v v)")")/vlib"
        mkdir -p "${build_dir}/modules" && cp -R "${vlib}/builtin" "${build_dir}/modules/" || return 1
        for patch_file in "${runner_dir}"/trace/patches/*.patch; do
            patch -s -p1 -d "${build_dir}/modules/builtin" < "${patch_file}" || return 1
        done
        modules="${build_dir}/modules|${modules}"
    fi
    skip=""
    for attempt in 1 2; do
        # shellcheck disable=SC2086
        "${rewrite}" "${build_dir}/untraced.v" ${skip} > main.v 2> /dev/null || break
        traced_output=$(v -g -w -d worlds_trace -path "${modules}|@vlib|@vmodules" \
            -o "${build_dir}/traced-program" . 2>&1)
        if [ $? -eq 0 ]; then
            mv "${build_dir}/traced-program" "${build_dir}/program" && touch "${build_dir}/traced"
            return
        fi
        skip=$(printf '%s\n' "${traced_output}" | sed -n 's/^main\.v:\([0-9]*\):[0-9]*: error:.*/\1/p' | sort -u)
        if [ -z "${skip}" ]; then
            break
        fi
    done
    cp "${build_dir}/untraced.v" main.v
    return 1
}

# The traced build and a world's preprocessor work on a copy of the code.
# The first build was of the code as it was written, so its errors and warnings are the ones that were printed.
cp -r "${program_dir}"/* "${source_dir}/" || exit 1
cd "${source_dir}" || exit 1

# V gives a function no way to learn the line it was called from.
# A library that needs the line can put preprocess/preprocess.v in the folder.
# It gets the path of the copy and changes it, so maze.move() on line 7 becomes maze.move_at(7).
if [ -f "${program_dir}/preprocess/preprocess.v" ]; then
    output=$(v -w -o "${build_dir}/preprocess" "${program_dir}/preprocess/preprocess.v" 2>&1 &&
        "${build_dir}/preprocess" "${source_dir}" 2>&1)
    exit_code=$?
    if [ ${exit_code} -ne 0 ]; then
        print_output
        exit ${exit_code}
    fi
fi

if build_traced; then
    exit 0
fi

if [ -f "${program_dir}/preprocess/preprocess.v" ]; then
    output=$(v -g -w -o "${build_dir}/program" . 2>&1)
    exit_code=$?
    if [ ${exit_code} -ne 0 ]; then
        print_output
    fi
fi

exit ${exit_code}
