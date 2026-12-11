# shellcheck shell=bash
command_dir() {
  local before=$1 git_c=$2 dir=${3:-$PWD} last_cd
  last_cd=$(grep -oE '(^|[;&|(])[[:space:]]*cd[[:space:]]+[^;&|[:space:]]+' <<<"$before" | tail -1 | sed -E 's/.*cd[[:space:]]+//')
  [[ -n $last_cd ]] && dir=$(_join_dir "$last_cd" "$dir")
  [[ -n $git_c ]] && dir=$(_join_dir "$git_c" "$dir")
  echo "$dir"
}

_join_dir() {
  local d=${1//[\"\']/}
  d=${d/#\~/$HOME}
  [[ $d == /* ]] && echo "$d" || echo "$2/$d"
}
