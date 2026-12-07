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
