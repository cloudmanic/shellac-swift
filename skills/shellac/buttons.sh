#!/bin/sh
#
# buttons.sh
# Shellac
#
# Created on 2026-12-26.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Shows answer buttons in the Shellac app for the terminal this runs in.
#
#   buttons.sh "Merge" "Not yet"    shows these buttons
#   buttons.sh                      takes the buttons away
#
# The buttons are a label on the terminal in Herdr Core, so every device that shows the
# terminal shows them. Outside Shellac this does nothing.

MAX_BUTTONS=4
MAX_LETTERS=30
LABEL="shellac.buttons"

# Core's program is often in a folder that an agent's shell does not search.
PATH="$HOME/.local/bin:$PATH"

# True when this terminal is a pane of Shellac. Other apps use Herdr Core too, and only
# Shellac puts this label on a terminal.
in_shellac() {
  [ -n "${HC_TERMINAL_ID:-}" ] || return 1
  hc get "$HC_TERMINAL_ID" --json 2>/dev/null | grep -q '"shellac\.pane"'
}

# Writes one text as a JSON string.
json_string() {
  printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"
}

# Says what is wrong with the buttons and stops.
refuse() {
  echo "No buttons were set. $1" >&2
  exit 1
}

if ! in_shellac; then
  echo "This terminal is not in Shellac. No buttons were set."
  exit 0
fi

if [ $# -eq 0 ]; then
  hc label "$HC_TERMINAL_ID" "$LABEL=" >/dev/null || exit 1
  echo "The buttons are gone."
  exit 0
fi

[ $# -le "$MAX_BUTTONS" ] || refuse "Use at most $MAX_BUTTONS buttons."

list=""
for text in "$@"; do
  case "$text" in
    *[![:space:]]*) ;;
    *) refuse "A button needs a text." ;;
  esac
  case "$text" in
    *[[:cntrl:]]*) refuse "A button is one line of text." ;;
  esac
  [ "${#text}" -le "$MAX_LETTERS" ] || refuse "\"$text\" is longer than $MAX_LETTERS letters."
  list="$list${list:+,}$(json_string "$text")"
done

hc label "$HC_TERMINAL_ID" "$LABEL=[$list]" >/dev/null || exit 1
echo "The buttons show in Shellac when your turn ends."
