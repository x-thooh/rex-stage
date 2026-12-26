#!/bin/sh
set -eu

repo="${REX_STAGE_REPO:-x-thooh/rex-stage}"
src_dir="${REX_STAGE_SRC:-$HOME/.local/share/rex-stage}"
config_file="${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"
config="$(dirname "$config_file")"
appdir="${APPDIR:-$HOME/Applications}"
bindir="${PREFIX:-$HOME/.local}/bin"

fail() { echo "rex-stage: $*" >&2; exit 1; }

render_lua_init() {
  awk -v appdir="$appdir" '{
    idx = index($0, "@APPDIR@")
    if (idx > 0) {
      print substr($0, 1, idx - 1) appdir substr($0, idx + 8)
    } else {
      print
    }
  }' "$1" > "$2"
}

[ "$(uname -s)" = Darwin ] || fail "rex-stage runs on macOS only."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "rex-stage needs macOS 14 or later. This Mac has $(sw_vers -productVersion)."
command -v jq >/dev/null 2>&1 || fail "rex-stage needs jq. Run: brew install jq"
command -v rex >/dev/null 2>&1 || fail "rex-stage needs Rex and its rex command: https://www.superlogical.com/rex/docs/installation"
rex_bin="$(command -v rex)"
rex version >/dev/null 2>&1 || fail "$rex_bin doesn't run. Check your Rex install."

# Seamless migration from legacy ~/.rexweb and ~/.rexstage -> ~/.rex-stage (preserves token so open panes reconnect cleanly).
mkdir -p "$HOME/.rex-stage"
for legacy_cfg in "$HOME/.rexweb" "$HOME/.rexstage"; do
  [ -d "$legacy_cfg" ] || continue
  for f in token config.json media-token custom.css fallback-html fallback-browser; do
    if [ -f "$legacy_cfg/$f" ] && [ ! -f "$HOME/.rex-stage/$f" ]; then
      if [ "$f" = "token" ] || [ "$f" = "media-token" ]; then
        (umask 077 && cp "$legacy_cfg/$f" "$HOME/.rex-stage/$f")
      else
        cp "$legacy_cfg/$f" "$HOME/.rex-stage/$f"
      fi
    fi
  done
  [ -f "$HOME/.rex-stage/token" ] && chmod 600 "$HOME/.rex-stage/token"
done
# Legacy Lua module directory (require("rexstage")).
if [ -d "$config/rexstage" ] && [ ! -d "$config/rex-stage" ]; then
  mkdir -p "$config/rex-stage"
  cp -R "$config/rexstage/." "$config/rex-stage/" 2>/dev/null || true
fi

# Detect local source checkout vs. one-line remote pipe (`curl -fsSL ... | sh`).
here=""
if [ -n "${0:-}" ] && [ -f "$0" ]; then
  cand="$(cd "$(dirname "$0")" && pwd -P)"
  [ -f "$cand/Makefile" ] && here="$cand"
fi

install_prebuilt() {
  arch="$(uname -m)"
  url="https://github.com/$repo/releases/latest/download/RexStage-macos-${arch}.tar.gz"
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' EXIT
  trap 'rm -rf "$tmp_dir"; exit 130' INT
  trap 'rm -rf "$tmp_dir"; exit 143' TERM

  if ! curl -fsSL "$url" -o "$tmp_dir/rex-stage.tar.gz" 2>/dev/null; then
    rm -rf "$tmp_dir"
    trap - EXIT INT TERM
    return 1
  fi
  tar -xzf "$tmp_dir/rex-stage.tar.gz" -C "$tmp_dir" || { rm -rf "$tmp_dir"; trap - EXIT INT TERM; return 1; }
  [ -d "$tmp_dir/RexStage.app" ] || { rm -rf "$tmp_dir"; trap - EXIT INT TERM; return 1; }

  echo "installing prebuilt RexStage.app ($arch)"
  mkdir -p "$appdir" "$bindir"
  rm -rf "$appdir/.RexStage.app.staging" "$appdir/.RexStage.app.old"
  cp -R "$tmp_dir/RexStage.app" "$appdir/.RexStage.app.staging"
  xattr -dr com.apple.quarantine "$appdir/.RexStage.app.staging" 2>/dev/null || true

  pkill -x RexStage 2>/dev/null || true
  pkill -x RexWeb 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x RexStage >/dev/null 2>&1 || break; sleep 0.05; done

  if [ -d "$appdir/RexWeb.app" ]; then
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$appdir/RexWeb.app" 2>/dev/null || true
    rm -rf "$appdir/RexWeb.app"
  fi
  if [ -d "$appdir/RexStage.app" ]; then mv "$appdir/RexStage.app" "$appdir/.RexStage.app.old"; fi
  mv "$appdir/.RexStage.app.staging" "$appdir/RexStage.app"
  rm -rf "$appdir/.RexStage.app.old"

  ln -sf "$appdir/RexStage.app/Contents/Resources/rex-stage" "$bindir/rex-stage"
  ln -sf "$bindir/rex-stage" "$bindir/rexweb"
  if [ -L "$bindir/rexstage" ]; then rm -f "$bindir/rexstage"; fi
  mkdir -p "$config/rex-stage"
  render_lua_init "$appdir/RexStage.app/Contents/Resources/init.lua" "$config/rex-stage/init.lua"
  if [ -f "$appdir/RexStage.app/Contents/Resources/uninstall.sh" ]; then
    mkdir -p "$src_dir"
    cp "$appdir/RexStage.app/Contents/Resources/uninstall.sh" "$src_dir/uninstall.sh"
    chmod +x "$src_dir/uninstall.sh"
  fi

  rm -rf "$tmp_dir"
  trap - EXIT INT TERM
  return 0
}

installed_via_prebuilt=0
if [ -z "$here" ] && [ "${REX_STAGE_FROM_SOURCE:-0}" != "1" ]; then
  if install_prebuilt; then
    installed_via_prebuilt=1
  fi
fi

if [ "$installed_via_prebuilt" -eq 0 ]; then
  if [ -z "$here" ]; then
    command -v git >/dev/null 2>&1 || fail "git is required to build from source."
    if [ -d "$src_dir/.git" ]; then
      echo "updating source in $src_dir"
      (git -C "$src_dir" fetch --depth 1 origin HEAD >/dev/null 2>&1 &&
        git -C "$src_dir" reset --hard FETCH_HEAD >/dev/null 2>&1) ||
        fail "failed to update $src_dir. Check your network connection or remove $src_dir and retry."
    else
      echo "cloning $repo into $src_dir"
      tmp_clone="$(mktemp -d "${TMPDIR:-/tmp}/rex-stage-clone.XXXXXX")"
      if ! git clone --depth 1 "https://github.com/$repo.git" "$tmp_clone/repo" >/dev/null; then
        rm -rf "$tmp_clone"
        fail "failed to clone https://github.com/$repo. Check your network connection."
      fi
      rm -rf "$src_dir"
      mkdir -p "$(dirname "$src_dir")"
      mv "$tmp_clone/repo" "$src_dir"
      rm -rf "$tmp_clone"
    fi
    here="$src_dir"
  fi
  xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1 ||
    fail "rex-stage needs the Xcode command line tools to build from source. Run: xcode-select --install, then run install again."
  echo "building RexStage.app"
  make -C "$here" install APPDIR="$appdir" PREFIX="$(dirname "$bindir")" >/dev/null
  mkdir -p "$config/rex-stage"
  render_lua_init "$here/lua/init.lua" "$config/rex-stage/init.lua"
fi

cfg="$HOME/.rex-stage/config.json"
if [ -f "$cfg" ] && jq -e 'type == "object"' "$cfg" >/dev/null 2>&1; then
  tmp="$(mktemp "$HOME/.rex-stage/.config.XXXXXX")"
  jq --arg b "$rex_bin" '.rex_bin = $b' "$cfg" > "$tmp" && mv "$tmp" "$cfg"
elif [ -f "$cfg" ]; then
  echo "warning: $cfg isn't valid JSON, so rex-stage ignores it. Fix it, then run install again." >&2
else
  jq -n --arg b "$rex_bin" '{rex_bin: $b}' > "$cfg"
fi

line='require("rex-stage").setup{}'
mkdir -p "$config"
if [ -f "$config_file" ] && grep -Eqs "require[[:space:]]*\(?[\"'](rexweb|rexstage)[\"']" "$config_file" && ! grep -Eqs "require[[:space:]]*\(?[\"']rex-stage[\"']" "$config_file"; then
  cp "$config_file" "$config_file.before-rex-stage"
  sed -i '' -E "s/require([[:space:]]*\(?[[:space:]]*[\"'])(rexweb|rexstage)([\"'])/require\1rex-stage\3/g" "$config_file"
  if rex config check "$config_file" >/dev/null 2>&1 || ! rex config check --help >/dev/null 2>&1; then
    echo "migrated require(\"rexstage\") -> require(\"rex-stage\") in $config_file"
    rm -rf "$config/rexweb" "$config/rexstage"
  else
    cp "$config_file.before-rex-stage" "$config_file"
    fail "migrating $config_file failed validation, so rex-stage put it back. Update require(\"rex-stage\").setup{} manually, then run: rex config reload"
  fi
elif ! grep -Eqs "require[[:space:]]*\(?[\"']rex-stage[\"']" "$config_file" 2>/dev/null; then
  had_cfg=0
  if [ -f "$config_file" ]; then
    had_cfg=1
    cp "$config_file" "$config_file.before-rex-stage"
  fi
  printf '\n%s\n' "$line" >> "$config_file"
  if rex config check "$config_file" >/dev/null 2>&1 || ! rex config check --help >/dev/null 2>&1; then
    echo "added $line to $config_file"
  else
    if [ "$had_cfg" -eq 1 ]; then
      cp "$config_file.before-rex-stage" "$config_file"
    else
      rm -f "$config_file"
    fi
    fail "adding $line made $config_file invalid, so rex-stage put it back. Add the line yourself, then run: rex config reload"
  fi
fi
rex config reload >/dev/null 2>&1 || echo "warning: rex config reload failed. Check $config_file with: rex config check" >&2

# Start RexStage immediately so any existing panes reconnect cleanly (retry once if LaunchServices is still tearing down the previous instance).
sleep 0.3
open -g "$appdir/RexStage.app" 2>/dev/null || { sleep 0.6; open -g "$appdir/RexStage.app"; }

echo
case ":$PATH:" in
  *":$bindir:"*) "$bindir/rex-stage" doctor || true ;;
  *)
    "$bindir/rex-stage" doctor || true
    echo
    echo "$bindir isn't on your PATH. Add it with:"
    echo "  echo 'export PATH=\"$bindir:\$PATH\"' >> ~/.zprofile && export PATH=\"$bindir:\$PATH\""
    echo "Until then, run $bindir/rex-stage"
    ;;
esac

if "$bindir/rex-stage" html-links status 2>/dev/null | grep -q '^Off'; then
  echo
  echo "Note: local .html files are not yet routed to RexStage.app."
  echo "      Run \"rex-stage html-links on\" (or set RexStage.app in Finder Get Info) if you want Cmd+click on .html in Rex to open in RexStage."
fi

echo
echo "rex-stage is installed. Press Shift-Cmd-B in Rex, or run: rex-stage open example.com"
