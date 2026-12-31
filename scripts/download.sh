#!/usr/bin/env bash
# Adapted from download.sh in vmware/packer-examples-for-vsphere (develop branch):
#   https://github.com/vmware/packer-examples-for-vsphere/blob/develop/download.sh
# © Broadcom. All Rights Reserved.
# The term "Broadcom" refers to Broadcom Inc. and/or its subsidiaries.
# SPDX-License-Identifier: BSD-2-Clause
#
# Changes from upstream: reads scripts/iso-catalog.json instead of project.json, drops the Red Hat
# and SUSE paths (this repo has neither), and runs on Windows under Git Bash, MSYS2, Cygwin or WSL:
# native jq.exe output has its CRLFs stripped, Windows paths (C:\iso, C:/iso) count as absolute,
# and checksums fall back to certutil or PowerShell when no *sum command is installed. Windows
# hosts without bash can use the PowerShell twin, scripts/download.ps1.

# Downloads a guest operating system ISO and verifies its checksum.
#
# Usage:
#
#   scripts/download.sh [options]
#
# - Each of --os, --dist, --version, and --arch skips its menu. The others are shown as menus.
# - With --auto-continue, nothing is prompted, an existing ISO that doesn't match the checksum is
#   replaced, and the script exits with status 0 when the ISO is downloaded and verified.
#
# Examples:
#
#   scripts/download.sh
#   scripts/download.sh --os Linux --dist "Ubuntu Server" --version 24.04 --auto-continue
#   scripts/download.sh --os Windows --dist "Windows Server" --version 2025 --auto-continue

set -euo pipefail

# True when running under Git Bash, MSYS2 or Cygwin on Windows. WSL is plain Linux.
is_windows=false
case "$(uname -s 2>/dev/null)" in
MINGW* | MSYS* | CYGWIN*) is_windows=true ;;
esac

# Native Windows builds of jq (the winget and scoop packages) write CRLF line endings, which would
# leave a \r on every value read from the catalogue. Strip it for every jq call.
jq() {
    command jq "$@" | tr -d '\r'
}

# Prints the directory of this script, following symbolic links relative to their directory.
script_dir() {
    local file=$1 dir
    while [[ -L "$file" ]]; do
        dir=$(cd -P -- "$(dirname -- "$file")" && pwd)
        file=$(readlink -- "$file")
        [[ "$file" == /* ]] || file="$dir/$file"
    done
    cd -P -- "$(dirname -- "$file")" && pwd
}

# Succeeds when a path is absolute. On Windows a drive path (C:\iso, C:/iso) is absolute too.
is_absolute() {
    [[ "$1" == /* ]] && return 0
    [[ "$is_windows" == true && "$1" =~ ^[A-Za-z]:[\\/] ]]
}

# Prints a path as an absolute path, relative to the working directory, without a trailing slash.
# On Windows, backslashes become forward slashes, which Git Bash, MSYS2 and Cygwin all accept.
absolute_path() {
    local path=$1
    if [[ "$is_windows" == true ]]; then
        path=${path//\\//}
    fi
    is_absolute "$path" || path="$PWD/$path"
    [[ "$path" == / ]] || path=${path%/}
    printf '%s' "$path"
}

# Prints the arguments in lower case.
lower() {
    printf '%s' "$*" | tr '[:upper:]' '[:lower:]'
}

script_path=$(script_dir "$0")
json_path="$script_path/iso-catalog.json"

os=""
dist=""
version=""
arch=""
auto_continue=false
run_check_dependencies=false
logging_enabled=false
log_file=""

# Colours are only used on a terminal, and not when NO_COLOR is set.
use_color=false
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    use_color=true
fi

# Removes the terminal escape sequences from the input.
strip_color() {
    sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g'
}

# Prints a message. Escape sequences in the message, such as \033[32m for a colour, are
# interpreted, but % is not, so a path or a value can't change the output.
say() {
    if [[ "$use_color" == true ]]; then
        printf '%b' "$1"
    else
        printf '%b' "$1" | strip_color
    fi
}

# Writes a message to the log file when logging is enabled.
log_message() {
    [[ "$logging_enabled" == true ]] || return 0
    printf '%s [%s]: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')" \
        "$(printf '%b' "$2" | strip_color)" >>"$log_file"
}

# Prints a message and writes it to the log. The type is error, warn, or info.
print_message() {
    say "$2"
    log_message "$1" "$2"
}

# Prints an error message.
error() {
    say "\033[0;31m✘ Error:\033[0m $1\n" >&2
    log_message error "$1"
}

# Prints an error message and exits, with status 1 unless another is given.
fail() {
    error "$1"
    exit "${2:-1}"
}

# Prints a warning message.
warn() {
    say "\033[0;33m$1\033[0m $2\n"
    log_message warn "$1 $2"
}

show_help() {
    printf 'Usage: %s [options]\n\n' "$(basename -- "$0")"
    printf 'Options:\n'
    printf '  --help, -h, -H       Display the help message.\n'
    printf '  --deps, -d, -D       Check the required dependencies.\n'
    printf '  --json, -j, -J       Specify the project file.\n'
    printf '                       Defaults to iso-catalog.json next to this script.\n'
    printf '  --os                 Specify the guest operating system (e.g., Linux, Windows).\n'
    printf '  --dist               Specify the distribution (e.g., Ubuntu Server, Windows Server).\n'
    printf '  --version            Specify the version (e.g., 24.04, 2025).\n'
    printf '  --arch               Specify the architecture (e.g., amd64, arm64).\n'
    printf '  --auto-continue      Download without prompts.\n'
    printf '                       Requires --os, --dist, and --version, and --arch when a version\n'
    printf '                       has more than one architecture.\n\n'
    printf 'Environment:\n'
    printf '  NO_COLOR             Set to any value to turn off the colours.\n\n'
    printf 'Windows:\n'
    printf '  Runs under Git Bash, MSYS2, Cygwin or WSL. Install jq with: winget install jqlang.jq\n'
    printf '  Without bash, use the PowerShell version: pwsh scripts/download.ps1\n'
}

# Prints an error and the help, and exits with status 2.
usage_error() {
    error "$1"
    printf '\n' >&2
    show_help >&2
    exit 2
}

# Fails unless the option has a value.
require_value() {
    if [[ $# -lt 2 || -z "$2" ]]; then
        usage_error "$1 requires a value."
    fi
}

while (($#)); do
    case "$1" in
    --help | -h | -H)
        show_help
        exit 0
        ;;
    --deps | -d | -D)
        run_check_dependencies=true
        shift
        ;;
    --json | -j | -J)
        require_value "$@"
        json_path=$(absolute_path "$2")
        shift 2
        ;;
    --os)
        require_value "$@"
        os=$2
        shift 2
        ;;
    --dist)
        require_value "$@"
        dist=$2
        shift 2
        ;;
    --version)
        require_value "$@"
        version=$2
        shift 2
        ;;
    --arch)
        require_value "$@"
        arch=$2
        shift 2
        ;;
    --auto-continue)
        auto_continue=true
        shift
        ;;
    *)
        usage_error "Invalid option: $1"
        ;;
    esac
done

# Prints the command that computes a checksum with the algorithm, or nothing when none is
# installed. The *sum commands come with GNU coreutils (and Git Bash); shasum and md5 come with
# macOS. On Windows, certutil and PowerShell are the fallbacks, through windows_checksum.
checksum_command() {
    case "$1" in
    sha256 | sha512 | sha1)
        if command -v "${1}sum" >/dev/null 2>&1; then
            printf '%s' "${1}sum"
        elif command -v shasum >/dev/null 2>&1; then
            printf 'shasum -a %s' "${1#sha}"
        elif [[ "$is_windows" == true ]] && windows_checksum_tool >/dev/null; then
            printf 'windows_checksum %s' "$1"
        fi
        ;;
    md5)
        if command -v md5sum >/dev/null 2>&1; then
            printf 'md5sum'
        elif command -v md5 >/dev/null 2>&1; then
            printf 'md5 -q'
        elif [[ "$is_windows" == true ]] && windows_checksum_tool >/dev/null; then
            printf 'windows_checksum md5'
        fi
        ;;
    esac
}

# Prints the first Windows tool that windows_checksum can use, or fails when there is none.
windows_checksum_tool() {
    local cmd
    for cmd in powershell pwsh certutil; do
        if command -v "$cmd" >/dev/null 2>&1; then
            printf '%s' "$cmd"
            return 0
        fi
    done
    return 1
}

# Prints the checksum of a file with a Windows tool, in lower case, in the "hash  file" format of
# the *sum commands. The arguments are the algorithm and the file. PowerShell comes first: a
# certutil on the PATH can be NSS's certutil (MSYS2's mingw-w64-nss) rather than Windows', so
# certutil output is only used when it is a hex hash.
windows_checksum() {
    local algorithm path tool hash=""
    algorithm=$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')
    path=$2
    # The Windows tools need a Windows path.
    if command -v cygpath >/dev/null 2>&1; then
        path=$(cygpath -w "$path")
    fi
    for tool in powershell pwsh certutil; do
        command -v "$tool" >/dev/null 2>&1 || continue
        case "$tool" in
        certutil)
            # Windows' certutil prints a header line, the hash, and a status line. Older versions
            # space the hash out in byte pairs.
            hash=$(MSYS2_ARG_CONV_EXCL='*' certutil -hashfile "$path" "$algorithm" 2>/dev/null |
                tr -d '\r' | sed -n '2p' | tr -d ' ') || hash=""
            ;;
        *)
            # The path and algorithm go in the environment: -Command joins any further arguments
            # into the script text, so a path with spaces or quotes would break it.
            # shellcheck disable=SC2016 # $env:... is PowerShell, not shell.
            hash=$(DOWNLOAD_HASH_PATH=$path DOWNLOAD_HASH_ALGORITHM=$algorithm "$tool" -NoProfile \
                -NonInteractive -Command \
                '(Get-FileHash -LiteralPath $env:DOWNLOAD_HASH_PATH -Algorithm $env:DOWNLOAD_HASH_ALGORITHM).Hash' \
                2>/dev/null | tr -d '\r') || hash=""
            ;;
        esac
        if [[ "$hash" =~ ^[0-9A-Fa-f]+$ ]]; then
            printf '%s  %s\n' "$(printf '%s' "$hash" | tr '[:upper:]' '[:lower:]')" "$2"
            return 0
        fi
    done
    return 1
}

# Prints how to install a missing command on this platform.
install_hint() {
    if [[ "$is_windows" == true ]]; then
        printf 'Install it with: winget install jqlang.jq (then open a new shell).'
    elif [[ "$(uname -s)" == Darwin ]]; then
        printf 'Install it with: brew install %s' "$1"
    else
        printf 'Install it with your package manager, e.g. sudo apt-get install %s' "$1"
    fi
}

# Prints each distinct checksum algorithm the project file uses, one per line.
list_checksum_algorithms() {
    jq -r '[.. | objects | .checksum_algorithm? // empty | ascii_downcase] | unique[]' "$json_path"
}

# Prints the result of each dependency check, and fails when a required one is missing.
check_dependencies() {
    local cmd algorithm found missing=false http_client=false
    if command -v jq >/dev/null 2>&1; then
        say "\033[0;32m[✔]\033[0m jq is installed.\n"
    else
        say "\033[0;31m[✘]\033[0m jq is not installed. $(install_hint jq)\n"
        missing=true
    fi
    for cmd in curl wget; do
        if command -v "$cmd" >/dev/null 2>&1; then
            say "\033[0;32m[✔]\033[0m $cmd is installed.\n"
            http_client=true
        fi
    done
    if [[ "$http_client" != true ]]; then
        say "\033[0;31m[✘]\033[0m Neither curl nor wget is installed.\n"
        missing=true
    fi
    # The checksum algorithms are read from the project file, so jq is needed.
    if command -v jq >/dev/null 2>&1 && [[ -f "$json_path" ]]; then
        while IFS= read -r algorithm; do
            [[ -n "$algorithm" ]] || continue
            found=$(checksum_command "$algorithm")
            if [[ -n "$found" ]]; then
                say "\033[0;32m[✔]\033[0m $algorithm: $found is installed.\n"
            else
                say "\033[0;31m[✘]\033[0m $algorithm: no command is installed for this checksum.\n"
                missing=true
            fi
        done < <(list_checksum_algorithms)
    fi
    [[ "$missing" != true ]]
}

dependencies_ok=true
if [[ "$run_check_dependencies" == true ]]; then
    check_dependencies || dependencies_ok=false
    printf '\n'
    if [[ "$auto_continue" != true ]]; then
        say "Press \033[32mEnter\033[0m to continue.\n"
        read -r || exit 1
    fi
    if [[ "$dependencies_ok" != true ]]; then
        exit 1
    fi
fi

if ! command -v jq >/dev/null 2>&1; then
    fail "jq is not installed. $(install_hint jq)"
fi

if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    fail "Neither curl nor wget is installed."
fi

if [[ ! -f "$json_path" ]]; then
    fail "Project file not found: $json_path"
fi

if ! jq -e . "$json_path" >/dev/null 2>&1; then
    fail "Project file is not valid JSON: $json_path"
fi

# Prints a setting from the project file, or the default when it is not set.
setting() {
    jq -r --arg name "$1" --arg default "$2" '.settings[$name] // $default | tostring' "$json_path"
}

# A relative ISO path is relative to this script.
iso_base_path=$(setting iso_base_path ../iso)
if [[ "$is_windows" == true ]]; then
    iso_base_path=${iso_base_path//\\//}
fi
is_absolute "$iso_base_path" || iso_base_path="$script_path/$iso_base_path"
rename_iso=$(setting rename_iso false)
cleanup_failed_iso_verification=$(setting cleanup_failed_iso_verification false)

# Set up logging before anything else is reported. A relative logging path is relative to the
# working directory.
if [[ "$(setting download_logging_enabled false)" == true ]]; then
    logging_path=$(absolute_path "$(setting download_logging_path .)")
    log_file="$logging_path/$(setting download_logging_filename download.log)"
    if mkdir -p -- "$logging_path" && touch -- "$log_file"; then
        logging_enabled=true
        log_message info "Log file: $log_file."
    else
        warn "Warning:" "Logging is disabled. The log file cannot be written: $log_file"
    fi
fi

project_name=$(jq -r '.project.name // ""' "$json_path")
project_version=$(jq -r '.project.version // ""' "$json_path")

clear_screen() {
    if [[ -t 1 ]]; then
        if command -v clear >/dev/null 2>&1; then
            clear
        else
            printf '\033[H\033[2J'
        fi
    fi
}

print_title() {
    local title="$project_name $project_version" subtitle="D O W N L O A D" line_width=80 padding
    padding=$(((line_width - ${#title}) / 2))
    ((padding > 0)) || padding=0
    say "\033[34m$(printf '%*s' "$padding" '')$title\033[0m\n"
    padding=$(((line_width - ${#subtitle}) / 2))
    say "\033[32m$(printf '%*s' "$padding" '')$subtitle\033[0m\n"
}

# Waits for Enter.
press_enter() {
    say "Press \033[32mEnter\033[0m to continue.\n"
    read -r || exit 1
}

# Displays the information about the project.
show_info() {
    clear_screen
    say "\033[32m$project_name\033[0m: \033[34m$project_version\033[0m\n\n"
    printf '%s\n\n' "$(jq -r '.project.description // ""' "$json_path")"
    printf 'Adapted from download.sh in https://github.com/vmware/packer-examples-for-vsphere\n'
    printf '(c) Broadcom. All Rights Reserved. BSD-2-Clause.\n\n'
    show_help
    press_enter
}

# The jq filter for the selected distribution or Windows type.
# shellcheck disable=SC2016 # $os and $dist are jq variables.
dist_filter='.os[] | select(.name == $os) | (.distributions // .types // [])[] | select(.description == $dist)'

list_os() {
    jq -r '.os[].name' "$json_path"
}

list_dists() {
    jq -r --arg os "$os" '.os[] | select(.name == $os) | (.distributions // .types // [])[] | .description' "$json_path" | sort
}

list_versions() {
    jq -r --arg os "$os" --arg dist "$dist" "$dist_filter"' | .versions | keys[]' "$json_path" | sort -V -r
}

list_archs() {
    jq -r --arg os "$os" --arg dist "$dist" --arg version "$version" \
        "$dist_filter"' | .versions[$version][]? | .architectures[].architecture' "$json_path"
}

# Prints the selected architecture entry from the project file as JSON.
arch_entry() {
    jq -c --arg os "$os" --arg dist "$dist" --arg version "$version" --arg arch "$arch" \
        "$dist_filter"' | .versions[$version][]? | .architectures[] | select(.architecture == $arch)' \
        "$json_path" | head -n 1
}

# Prints the version field of the selected version, such as 26-04-LTS for 26.04, which names the
# ISO directory and the renamed file.
version_name() {
    jq -r --arg os "$os" --arg dist "$dist" --arg version "$version" \
        "$dist_filter"' | .versions[$version][0].version // $version' "$json_path" | head -n 1
}

# Prints a field of the architecture entry, or nothing if it is missing.
entry_field() {
    printf '%s' "$1" | jq -r --arg field "$2" '.[$field] // empty'
}

# Loads the output lines of a command into the items array.
items=()
load_items() {
    local line
    items=()
    while IFS= read -r line; do
        if [[ -n "$line" ]]; then
            items+=("$line")
        fi
    done < <("$@")
}

# Prints the name of a selection option for messages.
option_noun() {
    case "$1" in
    --os) printf 'OS' ;;
    --dist) printf 'distribution' ;;
    --arch) printf 'architecture' ;;
    *) printf '%s' "${1#--}" ;;
    esac
}

# Selects one of the items into $selection. The preset value is used when it is given, and the
# menu is shown otherwise. Returns 1 when the user goes back.
#
# Arguments: the option name, the preset value, the menu heading, the prompt, the prefix for each
# item, and whether the menu offers back (b) or info (i).
selection=""
select_item() {
    local option=$1 preset=$2 heading=$3 prompt=$4 prefix=$5 extra=$6 noun input i
    local show_menu=true
    noun=$(option_noun "$option")

    if ((${#items[@]} == 0)); then
        fail "No $noun options found in $json_path."
    fi

    if [[ -n "$preset" ]]; then
        for i in "${items[@]}"; do
            if [[ "$i" == "$preset" ]]; then
                selection=$preset
                say "\033[0;32m✔ Selected $noun:\033[0m $selection\n"
                return 0
            fi
        done
        error "Unsupported $noun: $preset."
        say "\033[0;34mℹ Supported options are:\033[0m\n" >&2
        for i in "${items[@]}"; do
            say "\033[0;34m- $i\033[0m\n" >&2
        done
        exit 2
    fi

    if [[ "$auto_continue" == true ]]; then
        usage_error "--auto-continue requires $option."
    fi

    while true; do
        if [[ "$show_menu" == true ]]; then
            clear_screen
            print_title
            printf '\n%s:\n\n' "$heading"
            for i in "${!items[@]}"; do
                printf '%s: %s%s\n' "$((i + 1))" "$prefix" "${items[$i]}"
            done
            if [[ "$extra" == info ]]; then
                say '\nEnter \033[31mq\033[0m to quit or \033[34mi\033[0m for info.\n\n'
            else
                say '\nEnter \033[32mb\033[0m to go back, or \033[31mq\033[0m to quit.\n\n'
            fi
            show_menu=false
        fi

        if ! read -r -p "$prompt" input; then
            fail "No input. Exiting."
        fi
        case "$input" in
        [qQ])
            exit 0
            ;;
        [bB])
            if [[ "$extra" == back ]]; then
                return 1
            fi
            ;;
        [iI])
            if [[ "$extra" == info ]]; then
                show_info
                show_menu=true
                continue
            fi
            ;;
        *)
            if [[ "$input" =~ ^[0-9]+$ ]] && ((10#$input >= 1 && 10#$input <= ${#items[@]})); then
                selection=${items[10#$input - 1]}
                log_message info "Selected $noun: $selection"
                return 0
            fi
            ;;
        esac
        printf '\n'
        warn "Invalid Selection:" "Enter a number between 1 and ${#items[@]}."
        printf '\n'
    done
}

# Checks that a URL is reachable with curl or wget.
url_exists() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -o /dev/null --head "$1"
    else
        wget -q --spider "$1"
    fi
}

# Downloads a URL to a file with curl or wget, removing a partial file on failure.
download_file() {
    local destination=$1 url=$2
    if command -v curl >/dev/null 2>&1; then
        curl -fL -o "$destination" "$url" && return 0
    else
        wget -q -O "$destination" "$url" && return 0
    fi
    rm -f "$destination"
    return 1
}

# Prints the checksum for a file from a list in "hash  file" or "ALGO (file) = hash" format.
checksum_from_list() {
    tr -d '\r' <"$1" | awk -v name="$2" '
        $NF == name || $NF == "*" name { print $1; exit }
        $2 == "(" name ")" && $3 == "=" { print $4; exit }
    '
}

# Prints the checksum of a file with the given algorithm, or fails when no command computes it.
file_checksum() {
    local -a command
    read -r -a command <<<"$(checksum_command "$1")" || true
    if ((${#command[@]} == 0)); then
        error "No command is installed for the $1 checksum. Run with --deps to check."
        return 1
    fi
    "${command[@]}" "$2" | awk '{print $1}'
}

# Set by download_iso and its helpers.
download_dir=""
download_link=""
file_name=""
full_path=""

# Compares the downloaded file with the expected checksum, removing it on failure if configured.
# The optional third argument is a checksum file to remove with it.
verify_download() {
    local algorithm=$1 expected=$2 actual path
    local -a paths=("$full_path")
    if [[ -n "${3:-}" ]]; then
        paths+=("$3")
    fi
    actual=$(file_checksum "$algorithm" "$full_path") || actual=""
    actual=$(lower "$actual")
    expected=$(lower "$expected")

    printf '\n'
    print_message info "\033[32mVerifying:\033[0m \033[34m$algorithm\033[0m checksum for \033[34m$file_name\033[0m.\n"
    if [[ -n "$actual" && "$actual" == "$expected" ]]; then
        print_message info "Verification of checksum \033[32msuccessful\033[0m for \033[34m$file_name\033[0m.\n"
        print_message info "        - \033[32mExpected:\033[0m \033[34m$expected\033[0m\n"
        print_message info "        - \033[32mActual:\033[0m   \033[34m$actual\033[0m\n\n"
        return 0
    fi

    print_message error "Verification of checksum \033[31mfailed\033[0m for \033[34m$file_name\033[0m.\n"
    print_message info "        - \033[32mExpected:\033[0m \033[34m$expected\033[0m\n"
    print_message info "        - \033[31mActual:\033[0m   \033[34m$actual\033[0m\n\n"
    print_message error "Download \033[1m\033[31mfailed\033[0m for \033[34m$dist $version $arch\033[0m.\n"

    if [[ "$cleanup_failed_iso_verification" == true ]]; then
        for path in "${paths[@]}"; do
            if rm -f "$path" && [[ ! -e "$path" ]]; then
                print_message info "        - \033[32mRemoved:\033[0m \033[34m$path\033[0m.\n"
            else
                print_message info "        - \033[31mFailed to remove:\033[0m \033[34m$path\033[0m.\n"
            fi
        done
    fi
    printf '\n'
    return 1
}

# Renames the downloaded file after the distribution or type, version, and architecture.
rename_file() {
    local iso_name
    case "$arch" in
    amd64) iso_name=$(lower "$dist-$(version_name)-x86-64.iso" | tr ' ' '-') ;;
    arm64) iso_name=$(lower "$dist-$(version_name)-aarch64.iso" | tr ' ' '-') ;;
    *)
        print_message error "Unsupported architecture: \033[34m$arch\033[0m\n"
        return 0
        ;;
    esac
    if mv -- "$full_path" "$download_dir/$iso_name"; then
        print_message info "Renaming: \033[34m$file_name\033[0m => \033[34m$iso_name\033[0m.\n"
    else
        print_message error "Failed to rename \033[34m$full_path\033[0m.\n"
    fi
}

# Downloads and verifies the selected ISO.
# Returns 0 when the ISO is downloaded or already matches, 1 when it fails, 2 to go back to the
# distribution menu, and 3 to go back to the version menu.
download_iso() {
    local entry checksum_value checksum_algorithm expected_checksum checksum_file="" action status=0
    entry=$(arch_entry)
    checksum_value=$(entry_field "$entry" checksum)
    checksum_algorithm=$(lower "$(entry_field "$entry" checksum_algorithm)")
    download_dir="$iso_base_path/$(lower "$os/$dist/$(version_name)/$arch" | tr ' ' '-')"

    # Find the download link and filename.
    download_link=$(entry_field "$entry" download_link)
    file_name=$(entry_field "$entry" filename)
    [[ -n "$file_name" ]] || file_name=$(basename -- "${download_link%%\?*}")
    if ! url_exists "$download_link"; then
        printf '\n'
        warn "Invalid Data:" "Inaccessible URL in the project file: $download_link"
        return 1
    fi
    full_path="$download_dir/$file_name"
    mkdir -p -- "$download_dir"

    # Find the expected checksum before downloading.
    if [[ "$checksum_value" =~ ^https?:// ]]; then
        checksum_file="$download_dir/checksum"
        if ! download_file "$checksum_file" "$checksum_value"; then
            print_message error "Failed to download the checksum file: \033[34m$checksum_value\033[0m.\n"
            return 1
        fi
        expected_checksum=$(lower "$(checksum_from_list "$checksum_file" "$file_name")")
        if [[ -z "$expected_checksum" ]]; then
            print_message error "No checksum for \033[34m$file_name\033[0m in \033[34m$checksum_value\033[0m.\n"
            return 1
        fi
    else
        expected_checksum=$(lower "$checksum_value")
    fi

    # Reuse a matching file, or ask before replacing an existing one.
    if [[ -f "$full_path" ]]; then
        printf '\n'
        warn "Existing ISO file found:" "$full_path"
        if [[ -n "$expected_checksum" && "$(lower "$(file_checksum "$checksum_algorithm" "$full_path" || true)")" == "$expected_checksum" ]]; then
            print_message info "The existing file matches the checksum. Skipping the download.\n"
            if [[ "$rename_iso" == true ]]; then
                rename_file
            fi
            return 0
        fi
        if [[ -n "$expected_checksum" ]]; then
            warn "Checksum does not match." "The file may be corrupted."
        fi
        if [[ "$auto_continue" != true ]]; then
            while true; do
                read -r -p $'\nWould you like to (\e[32mc\e[0m)ontinue, go (\e[33mb\e[0m)ack, or (\e[31mq\e[0m)uit? ' action || exit 1
                log_message info "User selected: $action"
                case "$action" in
                [cC]*) break ;;
                [qQ]*) exit 0 ;;
                [bB]*) return 2 ;;
                esac
            done
        fi
    fi

    printf '\n'
    print_message info "\033[32mDownloading:\033[0m \033[34m$file_name\033[0m => \033[34m$download_dir\033[0m.\n\n"
    if ! download_file "$full_path" "$download_link"; then
        print_message error "Download \033[31mfailed\033[0m for \033[34m$download_link\033[0m.\n"
        return 1
    fi

    if [[ -z "$expected_checksum" ]]; then
        # The Microsoft Windows Evaluation Center does not publish checksums.
        printf '\n'
        print_message warn "No checksum is published for \033[34m$file_name\033[0m. Skipping verification.\n"
    else
        verify_download "$checksum_algorithm" "$expected_checksum" "$checksum_file" || status=$?
    fi

    if ((status == 0)) && [[ "$rename_iso" == true ]]; then
        rename_file
    fi
    return "$status"
}

# Steps through the menus and the download. Going back clears the selection for that menu and the
# ones after it. Returns the status of the download: 0 when it succeeded and 1 when it failed.
choose_and_download() {
    local state=os kind status
    while true; do
        case "$state" in
        os)
            load_items list_os
            select_item --os "$os" "Select a guest operating system" "Select a guest operating system: " "" info
            os=$selection
            state=dist
            ;;
        dist)
            load_items list_dists
            kind="$os distribution"
            if [[ "$os" == Windows ]]; then
                kind="$os type"
            fi
            if select_item --dist "$dist" "Select a $kind" "Enter a number of the $kind: " "" back; then
                dist=$selection
                state=version
            else
                os="" dist="" version="" arch=""
                state=os
            fi
            ;;
        version)
            load_items list_versions
            if select_item --version "$version" "Select a version" "Select a version: " "$dist " back; then
                version=$selection
                state=arch
            else
                dist="" version="" arch=""
                state=dist
            fi
            ;;
        arch)
            # A version with one architecture has no menu, unless --arch is given.
            load_items list_archs
            if ((${#items[@]} == 1)) && [[ -z "$arch" ]]; then
                arch=${items[0]}
                state=download
            elif select_item --arch "$arch" "Select an architecture" "Select an architecture: " "" back; then
                arch=$selection
                state=download
            else
                version="" arch=""
                state=version
            fi
            ;;
        download)
            status=0
            download_iso || status=$?
            case "$status" in
            2)
                dist="" version="" arch=""
                state=dist
                ;;
            3)
                version="" arch=""
                state=version
                ;;
            *)
                return "$status"
                ;;
            esac
            ;;
        esac
    done
}

while true; do
    status=0
    choose_and_download || status=$?

    # With --auto-continue, download a single ISO and exit with its status.
    if [[ "$auto_continue" == true ]]; then
        exit "$status"
    fi

    if ((status == 0)); then
        print_message info "Download completed successfully for $dist $version $arch.\n"
    fi

    while true; do
        read -r -p $'\nWould you like to (\e[32mc\e[0m)ontinue or (\e[31mq\e[0m)uit? ' action || exit "$status"
        log_message info "User selected: $action"
        case "$action" in
        [cC]*)
            os="" dist="" version="" arch=""
            break
            ;;
        [qQ]*)
            exit 0
            ;;
        esac
    done
done
