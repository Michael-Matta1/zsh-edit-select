#!/usr/bin/env bash
# Tests for the installer's terminal selection (--terminals / ZES_TERMINALS).
#
# Everything runs against a throwaway HOME; no real terminal config is touched.
# Detection and destructive modes are replaced where a test must not depend on,
# or change, the machine it runs on.
# Run: bash assets/tests/test-install-terminals.sh

# No `set -u`: the installer does not run with it, and Bash before 4.4 treats
# expanding one of its empty arrays as an unbound variable.
# shellcheck disable=SC2034

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
INSTALLER="$TEST_DIR/../auto-install/install.sh"
TEST_ROOT="$(mktemp -d)"

unset ZES_TERMINALS XDG_CONFIG_HOME

FAILS=0
CHECKS=0

pass() { CHECKS=$((CHECKS + 1)); }
fail() {
    CHECKS=$((CHECKS + 1))
    FAILS=$((FAILS + 1))
    echo "FAIL: $1"
    [[ -n "${2:-}" ]] && printf '      %s\n' "$2"
}

assert_eq() { # desc expected actual
    if [[ "$2" == "$3" ]]; then pass; else fail "$1" "expected [$2], got [$3]"; fi
}

assert_contains() { # desc haystack needle
    if [[ "$2" == *"$3"* ]]; then pass; else fail "$1" "[$3] not found in: $2"; fi
}

assert_file() { # desc path
    if [[ -f "$2" ]]; then pass; else fail "$1" "missing: $2"; fi
}

assert_not_contains() { # desc haystack needle
    if [[ "$2" != *"$3"* ]]; then pass; else fail "$1" "[$3] unexpectedly found in: $2"; fi
}

assert_absent() { # desc path
    if [[ ! -e "$2" ]]; then pass; else fail "$1" "unexpectedly exists: $2"; fi
}

new_home() {
    HOME="$(mktemp -d "$TEST_ROOT/home.XXXXXX")"
    export HOME
    mkdir -p "$HOME/.config"
}

kitty_config() { printf '%s' "$HOME/.config/kitty/kitty.conf"; }
ghostty_config() { printf '%s' "$HOME/.config/ghostty/config"; }

# End-to-end CLI run. Sets OUT and RC.
run_installer() {
    OUT="$(bash "$INSTALLER" --local --test-mode "$@" 2>&1 </dev/null)"
    RC=$?
}

# Run main with functions replaced, so detection is controlled and
# destructive modes are never executed. Sets OUT and RC.
run_stubbed() { # stub_code main_args...
    local stub="$1"
    shift
    # shellcheck disable=SC2016
    OUT="$(bash -c 'i="$1"; s="$2"; shift 2; source "$i" --local >/dev/null 2>&1; eval "$s"; main --test-mode "$@"' \
        _ "$INSTALLER" "$stub" "$@" 2>&1 </dev/null)"
    RC=$?
}

detect() { printf 'detect_terminals() { DETECTED_TERMINALS=(%s); }' "$*"; }

# Load the installer's modules without running main, with a throwaway HOME so
# the installer's log file never lands in the real one.
new_home
# shellcheck disable=SC1090
source "$INSTALLER" --local >/dev/null 2>&1 || {
    echo "FAIL: could not source $INSTALLER"
    exit 1
}
# Replace the installer's own exit trap with the test's cleanup.
trap 'rm -rf "$TEST_ROOT" "${ZES_INSTALL_TMPDIR:-}"' EXIT
CREATE_BACKUPS="n"

# ── List parsing ───────────────────────────────────────────────────────────
_zes_parse_terminals_list " Ghostty , KITTY,ghostty ,," >/dev/null
assert_eq "trims, lowercases and drops duplicates" "ghostty kitty" "${TERMINALS_REQUESTED[*]}"

out="$(_zes_parse_terminals_list "ghostty,bogus" 2>&1)"
assert_eq "an unknown terminal is an error" "1" "$?"
assert_contains "the error names the bad value" "$out" "bogus"
assert_contains "the error lists the valid values" "$out" "windows-terminal"

_zes_parse_terminals_list "ghostty,bogus" >/dev/null 2>&1
assert_eq "a failed parse leaves no partial selection" "0" "${#TERMINALS_REQUESTED[@]}"

_zes_parse_terminals_list " , " >/dev/null 2>&1
assert_eq "an empty list is an error" "1" "$?"

_zes_parse_terminals_list "kitty alacritty" >/dev/null 2>&1
assert_eq "names separated by a space are not one terminal" "1" "$?"

_zes_parse_terminals_list $'kitty\nbogus' >/dev/null 2>&1
assert_eq "nothing after a newline is dropped unchecked" "1" "$?"

_zes_parse_terminals_list $'kitty,\nghostty' >/dev/null 2>&1
assert_eq "a list wrapped over two lines keeps both names" "kitty ghostty" "${TERMINALS_REQUESTED[*]}"
TERMINALS_REQUESTED=()

# ── Invalid values stop before anything is written ─────────────────────────
new_home
run_installer --mode integrate --non-interactive --terminals bogus
assert_eq "an invalid --terminals value exits 1" "1" "$RC"
assert_contains "the CLI error names the value" "$OUT" "Unknown terminal: bogus"
assert_contains "the CLI error names the flag" "$OUT" "(from --terminals)"
assert_absent "an invalid flag writes no Kitty config" "$HOME/.config/kitty"
assert_absent "an invalid flag writes no Ghostty config" "$HOME/.config/ghostty"

new_home
ZES_TERMINALS=bogus run_installer --mode integrate --non-interactive
assert_eq "an invalid ZES_TERMINALS value exits 1" "1" "$RC"
assert_contains "the env error names the value" "$OUT" "Unknown terminal: bogus"
assert_contains "the env error names the variable" "$OUT" "(from ZES_TERMINALS)"
assert_absent "an invalid variable writes no Kitty config" "$HOME/.config/kitty"

new_home
ZES_TERMINALS=, run_installer --mode integrate --non-interactive
assert_eq "a ZES_TERMINALS without names exits 1" "1" "$RC"
assert_contains "the empty-list error names the variable" "$OUT" "ZES_TERMINALS requires at least one terminal"

new_home
run_installer --mode integrate --terminals --non-interactive
assert_eq "a forgotten value exits 1" "1" "$RC"
assert_contains "a forgotten value is reported" "$OUT" "Unknown terminal: --non-interactive"
assert_absent "a forgotten value writes nothing" "$HOME/.config/kitty"

# ── Selection ──────────────────────────────────────────────────────────────
new_home
run_stubbed "$(detect)" --mode integrate --non-interactive --terminals kitty
assert_eq "an undetected terminal can be requested" "0" "$RC"
assert_file "the requested terminal is configured" "$(kitty_config)"
assert_absent "other terminals are left alone" "$(ghostty_config)"

new_home
run_stubbed "$(detect)" --mode integrate --non-interactive --terminals=kitty
assert_eq "--terminals=<list> works" "0" "$RC"
assert_file "--terminals=<list> configures the terminal" "$(kitty_config)"

new_home
ZES_TERMINALS=kitty run_stubbed "$(detect)" --mode integrate --non-interactive
assert_eq "ZES_TERMINALS works" "0" "$RC"
assert_file "ZES_TERMINALS selects the terminal" "$(kitty_config)"

new_home
ZES_TERMINALS=kitty run_stubbed "$(detect)" --mode integrate --non-interactive --terminals ghostty
assert_file "the flag wins over ZES_TERMINALS" "$(ghostty_config)"
assert_absent "the environment list is not added to the flag" "$(kitty_config)"

new_home
ZES_TERMINALS="" run_stubbed "$(detect kitty)" --mode integrate --non-interactive
assert_eq "an empty ZES_TERMINALS keeps the default path" "0" "$RC"
assert_file "the default path configures detected terminals" "$(kitty_config)"

# ── ZES_TERMINALS is ignored by other modes ────────────────────────────────
for pair in update:run_plugin_update uninstall:run_uninstall conflicts:run_conflict_check_only \
    build-agents:run_build_agents_only setup-hooks:run_plugin_hook_action remove-hooks:run_plugin_hook_action; do
    new_home
    ZES_TERMINALS=bogus run_stubbed "${pair#*:}() { echo REACHED; }" --mode "${pair%%:*}"
    assert_eq "--mode ${pair%%:*} ignores ZES_TERMINALS" "0" "$RC"
    assert_contains "--mode ${pair%%:*} still runs" "$OUT" "REACHED"
done

new_home
ZES_TERMINALS=bogus run_installer --help
assert_eq "--help ignores ZES_TERMINALS" "0" "$RC"
assert_contains "--help documents the flag" "$OUT" "--terminals <list>"

# ── Idempotent re-run ──────────────────────────────────────────────────────
new_home
run_installer --mode integrate --non-interactive --terminals kitty
assert_eq "the first run exits 0" "0" "$RC"
first="$(cksum <"$(kitty_config)")"
run_installer --mode integrate --non-interactive --terminals kitty
assert_eq "the second run exits 0" "0" "$RC"
assert_eq "the second run changes nothing" "$first" "$(cksum <"$(kitty_config)")"

# ── Exit code: only an explicit list reports a failure ─────────────────────
# A file where the config directory should be makes the handler fail, as root too.
break_kitty() { : >"$HOME/.config/kitty"; }

new_home
break_kitty
run_installer --mode integrate --non-interactive --terminals kitty
assert_eq "a failed requested terminal exits 1" "1" "$RC"
assert_contains "the mode reports the failure" "$OUT" "Terminal configuration mode failed."
assert_not_contains "no success message precedes the failure" "$OUT" "Terminal configuration mode completed"
assert_not_contains "a mode that ran is not reported as not run" "$OUT" "Failed to run mode"

new_home
run_stubbed "run_terminal_config_only() { return 1; }" --mode integrate --terminals kitty
assert_contains "any other mode failure is still reported" "$OUT" "Failed to run mode: integrate"

new_home
break_kitty
ZES_TERMINALS=kitty run_installer --mode integrate --non-interactive
assert_eq "a failure from ZES_TERMINALS exits 1" "1" "$RC"

new_home
break_kitty
run_installer --mode integrate --non-interactive --terminals kitty,ghostty
assert_eq "one failed terminal of two exits 1" "1" "$RC"
assert_file "the remaining terminals are still configured" "$(ghostty_config)"

new_home
break_kitty
run_stubbed "$(detect kitty)" --mode integrate --non-interactive
assert_eq "without a list a failure still exits 0" "0" "$RC"
assert_contains "without a list the mode still completes" "$OUT" "Terminal configuration mode completed"
assert_not_contains "without a list no mode failure is reported" "$OUT" "Failed to run mode"

new_home
DETECTED_OS="macos"
TERMINALS_REQUESTED=(foot)
TERMINAL_CONFIG_FAILURES=0
configure_terminals >/dev/null 2>&1
assert_eq "a terminal that does not apply to the OS is not a failure" "0" "$TERMINAL_CONFIG_FAILURES"

for os in macos linux; do
    new_home
    DETECTED_OS="$os"
    TERMINALS_REQUESTED=(windows-terminal)
    TERMINAL_CONFIG_FAILURES=0
    configure_terminals >/dev/null 2>&1
    assert_eq "windows-terminal on $os is skipped, not failed" "0" "$TERMINAL_CONFIG_FAILURES"
done

new_home
break_kitty
DETECTED_OS="linux"
TERMINALS_REQUESTED=(kitty)
configure_terminals >/dev/null 2>&1
assert_eq "a failure does not abort a full install" "0" "$?"
TERMINALS_REQUESTED=()

# ── Skipped terminals are not recorded for verification ────────────────────
selected_for() { # os requested terminals
    (
        DETECTED_OS="$1"
        shift
        TERMINALS_REQUESTED=("$@")
        configure_terminals >/dev/null 2>&1
        echo "${TERMINALS_SELECTED_FOR_CONFIG[*]}"
    )
}

new_home
assert_eq "terminals that do not apply to Linux are not recorded" "ghostty" \
    "$(selected_for linux iterm2 ghostty windows-terminal)"
new_home
assert_eq "terminals that do not apply to macOS are not recorded" "kitty" \
    "$(selected_for macos foot konsole kitty windows-terminal)"
new_home
assert_eq "terminals that do not apply to WSL are not recorded" "" \
    "$(selected_for wsl konsole iterm2)"
new_home
break_kitty
assert_eq "a failed terminal is still recorded" "kitty ghostty" "$(selected_for linux kitty ghostty)"

# ── Nothing detected: no manual step when terminals were listed ────────────
# The stub is called by detect_terminals, not from this file.
# shellcheck disable=SC2329
manual_steps_without_terminals() { # requested terminals
    (
        TERMINALS_REQUESTED=("$@")
        MANUAL_STEPS=()
        DETECTED_OS="linux"
        unset KITTY_WINDOW_ID ALACRITTY_WINDOW_ID ALACRITTY_LOG WEZTERM_EXECUTABLE \
            TERM_PROGRAM VSCODE_INJECTION WSL_DISTRO_NAME WSL_INTEROP \
            KONSOLE_VERSION KONSOLE_DBUS_SESSION
        TERM=dumb
        command_exists() { return 1; }
        detect_terminals >/dev/null 2>&1
        echo "${#MANUAL_STEPS[@]}"
    )
}

assert_eq "a list needs no manual terminal step" "0" "$(manual_steps_without_terminals ghostty)"
assert_eq "without a list the manual step stays" "1" "$(manual_steps_without_terminals)"

# ── Full install: no Kitty offer for a list without kitty ──────────────────
# The stubs are called by offer_kitty_installation, not from this file.
# shellcheck disable=SC2329
kitty_offer() { # requested terminals
    (
        TERMINALS_REQUESTED=("$@")
        DETECTED_TERMINALS=()
        NON_INTERACTIVE=0
        command_exists() { return 1; }
        ask_yes_no() {
            echo ASKED
            return 1
        }
        offer_kitty_installation 2>&1
    )
}

assert_not_contains "a list without kitty gets no Kitty offer" "$(kitty_offer ghostty)" "ASKED"
assert_contains "a list with kitty still gets the offer" "$(kitty_offer ghostty kitty)" "ASKED"
assert_contains "without a list the offer is unchanged" "$(kitty_offer)" "ASKED"

# ── Conflict check: scans the listed terminals ─────────────────────────────
conflicting_kitty_config() {
    mkdir -p "$HOME/.config/kitty"
    printf '%s\n' 'map ctrl+shift+c no_op' >"$(kitty_config)"
}

new_home
conflicting_kitty_config
run_stubbed "$(detect)" --mode integrate --non-interactive --terminals kitty
assert_eq "a conflict in a listed terminal does not change the exit code" "0" "$RC"
assert_contains "a listed but undetected terminal is scanned" "$OUT" "potential conflict(s) for Kitty"
assert_not_contains "no all-clear for a listed terminal with a conflict" "$OUT" "No configuration conflicts detected"
assert_contains "the notice names the listed terminals as the scope" "$OUT" "checking all supported listed terminals"

new_home
conflicting_kitty_config
run_stubbed "$(detect kitty)" --mode integrate --non-interactive
assert_contains "without a list a detected terminal is still scanned" "$OUT" "potential conflict(s) for Kitty"
assert_contains "without a list the notice is unchanged" "$OUT" "checking all supported detected terminals"

new_home
conflicting_kitty_config
run_stubbed "$(detect kitty ghostty)" --mode integrate --non-interactive --terminals ghostty
assert_contains "a list scans the listed terminal" "$OUT" "No conflicts found for Ghostty"
assert_not_contains "a list does not scan unlisted detected terminals" "$OUT" "potential conflict(s) for Kitty"

new_home
conflicting_kitty_config
run_stubbed "$(detect)" --mode conflicts --non-interactive --terminals kitty
assert_contains "--mode conflicts scans the listed terminal" "$OUT" "potential conflict(s) for Kitty"

new_home
conflicting_kitty_config
run_stubbed "$(detect)" --mode conflicts --non-interactive
assert_not_contains "--mode conflicts without a list scans detected terminals only" "$OUT" "potential conflict(s) for Kitty"

scan_output() { # detected terminals, listed terminals
    (
        read -r -a DETECTED_TERMINALS <<<"$1"
        read -r -a TERMINALS_REQUESTED <<<"$2"
        NON_INTERACTIVE=1
        check_terminal_conflicts 2>&1
    )
}

new_home
assert_contains "no listed terminal can be scanned" "$(scan_output "" "konsole")" "No supported listed terminals available"
assert_contains "no detected terminal can be scanned" "$(scan_output "" "")" "No supported detected terminals available"

# The stub is called by check_conflicts, not from this file.
# shellcheck disable=SC2329
interactive_summary() { # detected terminals, listed terminals; the user stops after the menu
    (
        read -r -a DETECTED_TERMINALS <<<"$1"
        read -r -a TERMINALS_REQUESTED <<<"$2"
        NON_INTERACTIVE=0
        TOTAL_CONFLICTS=0
        ask_choice() { CHOICE_RESULT=$(($# - 1)); }
        check_conflicts 2>&1
    )
}

new_home
assert_contains "a stopped scan names the listed terminals" "$(interactive_summary "" "kitty ghostty")" \
    "skipped for one or more listed terminals"
assert_contains "a stopped scan names the detected terminals without a list" "$(interactive_summary "kitty ghostty" "")" \
    "skipped for one or more detected terminals"

# The stubs are called by check_terminal_conflicts, not from this file.
# shellcheck disable=SC2329
interactive_prompt() { # detected terminals, listed terminals; the user checks one terminal, then stops
    (
        read -r -a DETECTED_TERMINALS <<<"$1"
        read -r -a TERMINALS_REQUESTED <<<"$2"
        NON_INTERACTIVE=0
        TOTAL_CONFLICTS=0
        ask_choice() { CHOICE_RESULT=1; }
        ask_yes_no() { echo "PROMPT: $1"; return 1; }
        check_terminal_conflicts 2>&1
    )
}

assert_contains "the follow-up question names the listed terminals" "$(interactive_prompt "" "kitty ghostty")" \
    "for another listed terminal?"
assert_contains "the follow-up question names the detected terminals without a list" "$(interactive_prompt "kitty ghostty" "")" \
    "for another detected terminal?"

echo ""
if [[ $FAILS -eq 0 ]]; then
    echo "All $CHECKS checks passed."
    exit 0
fi
echo "$FAILS of $CHECKS checks failed."
exit 1
