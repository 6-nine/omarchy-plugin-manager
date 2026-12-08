#!/bin/bash
# Prints one JSON array describing every shell plugin, for the Plugins panel:
# live state from the running shell merged with each manifest's description,
# plus whether a user plugin is a git checkout (updatable) or a symlink.
set -euo pipefail

state=$(omarchy-shell shell listPlugins)
catalog=$(omarchy-plugin-catalog)
plugins_dir="$HOME/.config/omarchy/plugins"
shell_json="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/shell.json"

# The bar layout as section -> [widget ids], for the location editor. Entries
# are {"id": ...} objects or bare id strings; anything else is dropped.
layout=$(jq -c '
  (.bar.layout? // {}) as $l
  | if ($l | type) != "object" then {} else $l end
  | with_entries(select(.value | type == "array")
      | .value |= ([ .[] | if type == "object" then (.id // "") elif type == "string" then . else "" end
                     | tostring | .[0:120] ] | .[0:64]))
' "$shell_json" 2>/dev/null || echo '{}')
[[ -n $layout ]] || layout='{}'

# Directories under the user plugin folder that are git checkouts.
git_dirs=$(
  for d in "$plugins_dir"/*/; do
    if [[ -d $d/.git ]]; then basename "$d"; fi
  done | jq -R . | jq -s .
)
link_dirs=$(
  for d in "$plugins_dir"/*; do
    if [[ -L $d ]]; then basename "$d"; fi
  done | jq -R . | jq -s .
)

jq -n --argjson state "$state" --argjson catalog "$catalog" \
  --argjson git "$git_dirs" --argjson links "$link_dirs" --argjson layout "$layout" --arg pdir "$plugins_dir/" '
  ($catalog | map({key: .id, value: .}) | from_entries) as $cat
  | ["left","centerBegin","center","centerEnd","right","tray"] as $sections
  | ([ $sections[] as $sec | ($layout[$sec] // []) | to_entries[]
       | {id: .value, section: $sec, index: .key} ]
     | reduce .[] as $e ({}; if has($e.id) then . else .[$e.id] = $e end)) as $where
  | { layout: ($sections | map({key: ., value: ($layout[.] // [])}) | from_entries),
      plugins: [ $state[] | . as $s | ($cat[$s.id] // {}) as $c
      | (($c.sourceDir // "") | tostring) as $src
      | (if ($src | startswith($pdir)) then ($src | ltrimstr($pdir) | split("/")[0]) else "" end) as $dir
      | {
          id: ($s.id | tostring | .[0:120]),
          name: (($s.name // $c.name // $s.id) | tostring | .[0:80]),
          description: (($c.description // "") | tostring | gsub("\\s+"; " ") | .[0:220]),
          kinds: (($s.kinds // []) | map(tostring | .[0:24]) | .[0:4]),
          enabled: ($s.enabled == true),
          canDisable: ($s.canDisable != false),
          firstParty: ($s.firstParty == true),
          cloned: ((($s.clonedFrom // "") | tostring) != ""),
          dir: $dir,
          git: ($dir != "" and ($git | index($dir)) != null),
          linked: ($dir != "" and ($links | index($dir)) != null),
          section: ($where[$s.id].section // ""),
          index: ($where[$s.id].index // -1)
        } ] | .[0:400] }
'
