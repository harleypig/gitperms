#!/bin/sh
# Compare the ruleset records in this directory with the live rulesets.
#
#   .github/rulesets/check-live.sh OWNER/REPO
#
# Exits 0 when they match, 1 when they do not, 2 when the comparison could
# not be made. It only reads. Needs `gh` (with a token in GH_TOKEN) and `jq`.
#
# Records and live rulesets pair up by name, and one without the other is a
# difference. Each side is reduced before comparing:
#
# - Only name, target, enforcement, conditions, rules and, where the token can
#   read it, bypass_actors are compared. The rest of a live ruleset (ids,
#   dates, links) describes it, not what it does.
# - A field that is false, null, 0 or empty counts the same as a missing one,
#   on both sides. When a ruleset is read back, GitHub fills some of these in
#   and leaves others out. A field that has been turned on is never empty, so
#   that difference still shows.
# - Lists are sorted; their order means nothing to GitHub.
#
# bypass_actors is returned only to a caller with write access to the ruleset
# (GitHub's REST reference, "Get a repository ruleset"). When it is absent the
# script says it was not compared. Run it as an administrator to compare it.

set -eu

repo=${1:?usage: check-live.sh OWNER/REPO}
dir=$(cd "$(dirname "$0")" && pwd)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

reduce='
  def strip:
    if type == "object" then
      map_values(strip)
      | with_entries(select(.value | IN(false, null, 0, "", [], {}) | not))
    elif type == "array" then map(strip) | sort
    else . end;
  {name, target, enforcement, conditions, rules, bypass_actors} | strip'

unreadable() {
  echo "::error::$1"
  exit 2
}

status=0

drift() {
  echo "::error::$1"
  status=1
}

#------------------------------------------------------------------------------
# Fetch every live ruleset the repository itself defines.

gh api --paginate "repos/$repo/rulesets?includes_parents=false&per_page=100" \
  --jq '.[].id' > "$tmp/ids" || unreadable "could not list the rulesets of $repo"

mkdir "$tmp/live"

while read -r id; do
  gh api "repos/$repo/rulesets/$id" > "$tmp/live/$id.json" ||
    unreadable "could not read ruleset $id"
done < "$tmp/ids"

#------------------------------------------------------------------------------
# Every record has a live ruleset, and the two match.

: > "$tmp/recorded"

for record in "$dir"/*.json; do
  [ -f "$record" ] || unreadable "no ruleset records in $dir"

  file=$(basename "$record")
  name=$(jq -er .name "$record") || unreadable "$file has no name"
  printf '%s\n' "$name" >> "$tmp/recorded"

  live=
  for candidate in "$tmp"/live/*.json; do
    [ -f "$candidate" ] || continue

    if [ "$(jq -r .name "$candidate")" = "$name" ]; then
      live=$candidate
    fi
  done

  if [ -z "$live" ]; then
    drift "$file: no live ruleset is named \"$name\""
    continue
  fi

  jq -S "$reduce" "$record" > "$tmp/want" || unreadable "could not reduce $file"
  jq -S "$reduce" "$live" > "$tmp/have" || unreadable "could not reduce \"$name\""

  if ! jq -e 'has("bypass_actors")' "$live" > /dev/null; then
    echo "::notice::$file: bypass_actors not compared; this token cannot read it"
    jq 'del(.bypass_actors)' "$tmp/want" > "$tmp/want.public"
    mv "$tmp/want.public" "$tmp/want"
  fi

  if diff -u --label "$file" --label "live: $name" "$tmp/want" "$tmp/have"; then
    echo "$file: matches the live ruleset"

  else
    drift "$file differs from the live ruleset \"$name\""
  fi
done

#------------------------------------------------------------------------------
# Every live ruleset has a record.

for candidate in "$tmp"/live/*.json; do
  [ -f "$candidate" ] || continue

  name=$(jq -r .name "$candidate")

  if ! grep -qxF -e "$name" "$tmp/recorded"; then
    drift "live ruleset \"$name\" has no record in .github/rulesets"
  fi
done

exit "$status"
