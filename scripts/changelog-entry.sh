#!/bin/sh
#
# changelog-entry.sh
# Shellac
#
# Created on 2026-12-13.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Writes the shellacapp.com changelog entry for one release. Claude reads the commits since
# the last release and writes content/changelog/<version>.md in a checkout of the website.
# The "Website changelog" GitHub Action runs this after each release.
#
# Usage: scripts/changelog-entry.sh <version> <platforms> <website folder> [<last release tag>]
#   platforms: what the release covers, such as "Mac" or "iPhone and iPad".
#   With no last release tag, the last 40 commits are read.
# Needs ANTHROPIC_API_KEY, curl and jq. Run it from the commit the release was built from.
# PREVIEW=1 prints the entry instead of writing it.

set -eu
VERSION="$1"
PLATFORMS="$2"
SITE="$3"
SINCE="${4:-}"
OUT="$SITE/content/changelog/$VERSION.md"

if [ -e "$OUT" ] && [ "${PREVIEW:-}" != 1 ]; then
  echo "$OUT already exists."
  exit 0
fi

if [ -n "$SINCE" ]; then
  COMMITS=$(git log --no-merges --format='- %s%n%n%b' "$SINCE..HEAD")
else
  COMMITS=$(git log --no-merges --format='- %s%n%n%b' -40)
fi
if [ -z "$COMMITS" ]; then
  echo "No commits since $SINCE, so there is nothing to write."
  exit 0
fi

# The newest entry on the site shows Claude the format and the voice.
EXAMPLE_FILE=$(ls "$SITE/content/changelog" | grep -v '^_' | grep -vx "$VERSION.md" | sort -V | tail -1)
EXAMPLE=$(cat "$SITE/content/changelog/$EXAMPLE_FILE")

SYSTEM="You write one entry for the changelog on shellacapp.com, the website of Shellac. Shellac is a native app for Mac, iPhone and iPad that runs terminals and coding agents, such as Claude Code, on your own machines over SSH.

Voice: plain and calm. Short sentences. No hype words. Say what the app does not do when it matters. Write for people who use the app, not for the people who build it.

Write only about changes that a person who uses Shellac on $PLATFORMS can see or feel. Leave out build scripts, releases, CI, signing, tests, docs, the website, code clean-up, and changes that are only for other platforms. Join the commits about one feature into one item.

The fields:
- title: a short headline of two to five words that ends with a period, such as \"The first coat.\" Do not reuse the title of the example.
- description: one sentence for search engines that names the version and the main changes.
- body: Markdown. Start with one short sentence about the release. Then use the sections ### New, ### Better and ### Fixed, in that order, and leave out a section that has nothing in it. Each item is a bullet of one or two sentences. Show keys with <kbd>, one key in each tag, such as <kbd>⇧</kbd><kbd>⌘</kbd><kbd>S</kbd>. Put the names of menu items and buttons in bold. Do not repeat the version number or the title in the body. If nothing that a person can see changed, write one short item under ### Better that says so plainly."

PROMPT="Version: $VERSION
Platforms: $PLATFORMS

The newest entry already on the site, to show the format:
<example>
$EXAMPLE
</example>

The commits in this release, newest first:
<commits>
$COMMITS
</commits>"

SCHEMA='{"type":"object","properties":{"title":{"type":"string"},"description":{"type":"string"},"body":{"type":"string"}},"required":["title","description","body"],"additionalProperties":false}'

# The fallback model answers if Claude's safety checks decline the request.
REQUEST=$(jq -n --arg system "$SYSTEM" --arg prompt "$PROMPT" --argjson schema "$SCHEMA" '{
  model: "claude-opus-5-5",
  max_tokens: 16000,
  fallbacks: "default",
  output_config: {effort: "high", format: {type: "json_schema", schema: $schema}},
  system: $system,
  messages: [{role: "user", content: $prompt}]
}')

RESPONSE=$(curl -sS --fail-with-body https://api.anthropic.com/v1/messages \
  -H "Content-Type: application/json" \
  -H "x-api-key: $ANTHROPIC_API_KEY" \
  -H "anthropic-version: 2026-10-21" \
  -H "anthropic-beta: server-side-fallback-2026-07-01" \
  -d "$REQUEST")

STOP=$(echo "$RESPONSE" | jq -r '.stop_reason')
if [ "$STOP" != "end_turn" ]; then
  echo "Claude did not finish the entry (stop reason: $STOP)." >&2
  exit 1
fi
ENTRY=$(echo "$RESPONSE" | jq -r '[.content[] | select(.type == "text") | .text] | join("")')

# jq writes each value as a JSON string, which YAML reads as a quoted string.
TITLE=$(echo "$ENTRY" | jq '.title')
DESCRIPTION=$(echo "$ENTRY" | jq '.description')
BODY=$(echo "$ENTRY" | jq -r '.body')
# The time of day puts a release above an earlier one from the same day.
DATE=$(TZ=America/Los_Angeles date +%Y-%m-%dT%H:%M:%S%z | sed 's/\(..\)$/:\1/')

# Prints the entry file: the site's file header and front matter, then Claude's text.
write_entry() {
  echo "---"
  echo "# $VERSION.md"
  echo "# shellacapp.com"
  echo "#"
  echo "# Created on $(TZ=America/Los_Angeles date +%Y-%m-%d)."
  echo "# Copyright © $(date +%Y) Cloudmanic Labs, LLC. All rights reserved."
  echo "title: $TITLE"
  echo "description: $DESCRIPTION"
  echo "version: \"$VERSION\""
  echo "date: $DATE"
  echo "platforms: \"$PLATFORMS\""
  echo "---"
  echo
  printf '%s\n' "$BODY"
}

if [ "${PREVIEW:-}" = 1 ]; then
  write_entry
else
  write_entry > "$OUT"
  echo "Wrote $OUT"
fi
