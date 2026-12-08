#!/usr/bin/env bash

download_source() (
  local install_type="$1"
  local version="$2"
  local download_path="$3"
  local download_url
  local temporary_archive

  download_url="$(get_download_url "$install_type" "$version")" || return
  temporary_archive="$(mktemp "${download_path}.XXXXXX")" || return
  trap 'rm -f "$temporary_archive"' EXIT

  curl -fsSL --output "$temporary_archive" "$download_url" &&
    mv -f "$temporary_archive" "$download_path"
)

get_download_url() {
  local install_type="$1"
  local version="$2"
  local lua_type

  lua_type="$(get_lua_type "$version")"

  if [ "${lua_type}" = "Lua" ]; then
    echo "https://www.lua.org/ftp/lua-${version}.tar.gz"
  elif [ "${lua_type}" = "LuaJIT" ]; then
    local archive_ref
    archive_ref="$(get_luajit_archive_ref "$(get_lua_version "$version")")" || return
    echo "https://github.com/LuaJIT/LuaJIT/archive/${archive_ref}.tar.gz"
  fi
}

get_luajit_archive_ref() {
  local snapshot_pattern='^2\.1\.0-[0-9]{4}-[0-9]{2}-[0-9]{2}(-([0-9a-f]{40}))?$'
  if [[ "$1" =~ $snapshot_pattern ]]; then
    if [ -n "${BASH_REMATCH[2]}" ]; then
      echo "${BASH_REMATCH[2]}"
    else
      resolve_luajit_snapshot "$1"
    fi
    return $?
  fi

  # commit hashes corresponding to deleted tags, collected from forks
  case "$1" in
    2.0.1) echo "92699e9ea9371173eb0d9f5fefa703878059009c" ;;
    2.0.2) echo "21af151af28d4b3524684b106bd19b02484f67f1" ;;
    2.0.3) echo "880ca300e8fb7b432b9d25ed377db2102e4cb63d" ;;
    2.0.4) echo "69e5342eb893815b18a1ec84ba74b0e0d1cc9beb" ;;
    2.0.5) echo "0bf80b07b0672ce874feedcc777afe1b791ccb5a" ;;
    2.1.0-beta1) echo "fb77f7dee7fff698736b48392a6057c60d0d7c2b" ;;
    2.1.0-beta2) echo "3e4a196777450f7db11067e93a17655ba3ee0d53" ;;
    2.1.0-beta3) echo "8271c643c21d1b2f344e339f559f2de6f3663191" ;;
    *) echo "refs/tags/v$1" ;;
  esac
}

list_luajit_snapshots() {
  # list the first `count` merges
  local count="10"
  local history

  history="$(luajit_merge_history)" || return
  # Select distinct dates and list them oldest first for asdf.
  awk -v limit="$count" '
    NF {
      sub(/-[^-]+$/, "")
      if (!seen[$0]++) versions[++n] = $0
      if (n == limit) exit
    }
    END { while (n) print versions[n--] }
  ' <<<"$history"
}

luajit_cache_file() {
  printf '%s\n' "${XDG_CACHE_HOME:-$HOME/.cache}/asdf-lua/luajit-v2.1-merges"
}

find_luajit_snapshot() {
  # The cache is newest first, so the last match is the first merge of the day.
  awk -v prefix="LuaJIT-$1-" '
    index($0, prefix) == 1 { commit = substr($0, length(prefix) + 1) }
    END { if (commit) print commit }
  '
}

resolve_luajit_snapshot() {
  local version="$1"
  local cache_file history commit=""

  cache_file="$(luajit_cache_file)"
  if [ -r "$cache_file" ]; then
    commit="$(find_luajit_snapshot "$version" <"$cache_file")" || return
  fi
  if [ -z "$commit" ]; then
    history="$(luajit_merge_history)" || return
    commit="$(find_luajit_snapshot "$version" <<<"$history")" || return
  fi
  if [ -z "$commit" ]; then
    printf 'No first-parent LuaJIT merge found for %s.\n' "${version#2.1.0-}" >&2
    return 1
  fi
  printf '%s\n' "$commit"
}

luajit_merge_history() {
  local upstream="https://github.com/LuaJIT/LuaJIT.git"
  local cache_file cached_tip="" cached_history="" remote_ref

  cache_file="$(luajit_cache_file)"
  if [ -r "$cache_file" ]; then
    { IFS= read -r cached_tip && cached_history="$(cat)"; } <"$cache_file" || cached_tip=""
  fi

  if remote_ref="$(GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code "$upstream" refs/heads/v2.1)"; then
    if [ "${remote_ref%%$'\t'*}" = "$cached_tip" ]; then
      printf '%s\n' "$cached_history"
      return
    fi
    if refresh_luajit_merge_history "$upstream" "$cache_file"; then
      return
    fi
  fi
  if [ -z "$cached_history" ]; then
    return 1
  fi
  echo "Could not refresh LuaJIT merge history. Using cached snapshots." >&2
  printf '%s\n' "$cached_history"
}

refresh_luajit_merge_history() (
  local upstream="$1" cache_file="$2"
  local tip history workspace staged

  workspace="$(mktemp -d "${TMPDIR:-/tmp}/asdf-luajit.XXXXXX")" || return
  trap 'rm -rf -- "$workspace"' EXIT
  GIT_TERMINAL_PROMPT=0 git clone --bare --quiet --filter=tree:0 --single-branch --branch v2.1 \
    "$upstream" "$workspace/repo" || return
  tip="$(git -C "$workspace/repo" rev-parse v2.1)" || return
  history="$(TZ=UTC git -C "$workspace/repo" log "$tip" --first-parent --merges \
    --date=format-local:%Y-%m-%d --format='LuaJIT-2.1.0-%cd-%H')" || return

  if mkdir -p "${cache_file%/*}" && staged="$(mktemp "$cache_file.XXXXXX")"; then
    if ! printf '%s\n' "$tip" "$history" >"$staged" || ! mv -f "$staged" "$cache_file"; then
      rm -f -- "$staged"
    fi
  fi
  printf '%s\n' "$history"
)

get_lua_type() {
  IFS='-' read -ra version_info <<<"$1"
  if [ "${version_info[0]}" = "LuaJIT" ]; then
    echo "LuaJIT"
  else
    echo "Lua"
  fi
}

get_lua_version() {
  local version="$1"

  if [[ "$version" == LuaJIT-* ]]; then
    # For LuaJIT, remove the "LuaJIT-" prefix
    echo "${version#LuaJIT-}"
  else
    # For regular Lua, return as-is
    echo "$version"
  fi
}

get_download_file_path() {
  local install_type="$1"
  local version="$2"
  local tmp_download_dir="$3"
  local lua_type
  local lua_version

  lua_type="$(get_lua_type "$version")"
  lua_version="$(get_lua_version "$version")"

  if [ "${lua_type}" = "Lua" ]; then
    local pkg_name="lua-${lua_version}.tar.gz"
  else
    local pkg_name="v${lua_version}.tar.gz"
  fi

  echo "$tmp_download_dir/$pkg_name"
}

get_latest_luarocks_version() {
  curl_opts=(-fsSL)
  if [ -n "${GITHUB_API_TOKEN:-}" ]; then
    curl_opts=("${curl_opts[@]}" -H "Authorization: token ${GITHUB_API_TOKEN}")
  fi
  curl "${curl_opts[@]}" "https://api.github.com/repos/luarocks/luarocks/releases/latest" |
    grep '"tag_name"' | cut -d\" -f4 | cut -c2-
}
