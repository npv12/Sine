#!/bin/bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

set -Eeuo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
base="$(cd "$(dirname "$0")" && pwd)"
kind="$(cat "$base/kind")"
case "$kind" in sine|nebula) ;; *) exit 1 ;; esac
phase="$1"
shift

fail() {
  echo "$*" >&2
  exit 1
}

validate_profile() {
  local profile device path actual_device relative parent
  profile="$(/usr/bin/osascript -l JavaScript "$base/configure.jxa" validate "$kind" "$HOME")" || return 1
  [[ -n "$profile" ]] || fail "Cannot resolve a nonempty Zen profile path"
  device="$(stat -L -f %d "$HOME/Library/Application Support")" || return 1
  for path in "$profile" "$profile/chrome" "$profile/chrome/JS" \
    "$profile/chrome/utils" "$profile/chrome/sine-mods" \
    "$profile/chrome/sine-mods/Nebula" \
    "$HOME/Library/Application Support/ZenForkBackups" \
    "$HOME/Library/Caches/zen/Profiles/$(basename "$profile")/startupCache" \
    "$profile/startupCache"; do
    if [[ -e "$path" ]]; then
      actual_device="$(stat -L -f %d "$path")" || return 1
      if [[ "$actual_device" != "$device" ]]; then
        fail "Profile, component directories, backups, and caches must be on the same filesystem"
      fi
    fi
  done
  if [[ "$kind" = nebula ]]; then
    for path in "$profile/chrome" "$profile/chrome/sine-mods" "$profile/chrome/sine-mods/Nebula"; do
      [[ ! -L "$path" ]] || fail "Managed Nebula parent directories must not be symlinks"
    done
    while IFS= read -r relative; do
      parent="$(dirname "${relative#./}")" || return 1
      while [[ "$parent" != . ]]; do
        path="$profile/chrome/sine-mods/Nebula/$parent"
        if [[ -L "$path" || ( -e "$path" && ! -d "$path" ) ]]; then
          fail "Managed Nebula parent paths must be directories, not symlinks or files"
        fi
        parent="$(dirname "$parent")" || return 1
      done
    done < "$base/theme-excludes"
  fi
  echo "$profile"
}

if [[ "$phase" = validate ]]; then
  [[ "$(id -u)" -ne 0 ]] || fail "Profile validation must not run as root"
  validate_profile
  exit 0
fi

if [[ "$phase" = install ]]; then
  [[ "$(id -u)" -ne 0 ]] || fail "Application installation must not run as root"
  validate_profile
  if [[ "$kind" = sine ]]; then
    app=/Applications/Zen.app
    [[ "$(stat -L -f %u "$app")" = "$(id -u)" ]] || fail "Zen must be owned by the logged-in user"
    resources="$app/Contents/Resources"
    [[ -w "$resources" ]] || fail "Zen resources are not writable by the app owner"
    backups="$HOME/Library/Application Support/ZenForkBackups"
    mkdir -p "$backups"
    backup="$(mktemp -d "$backups/sine-app.XXXXXXXX")"
    files=(config.js defaults/pref/config-prefs.js)
    for file in "${files[@]}"; do
      if [[ -e "$resources/$file" ]]; then
        mkdir -p "$backup/$(dirname "$file")"
        cp -L "$resources/$file" "$backup/$file"
      fi
    done
    rollback_app() {
      trap - ERR
      set +e
      for file in "${files[@]}"; do
        if [[ -f "$backup/$file" ]]; then
          ditto "$backup/$file" "$resources/$file"
        elif [[ -f "$resources/$file" ]]; then
          mkdir -p "$backup/added/$(dirname "$file")"
          mv "$resources/$file" "$backup/added/$file"
        fi
      done
      echo "Installation failed. Application backup: $backup" >&2
      exit 1
    }
    trap rollback_app ERR
    for file in "${files[@]}"; do
      mkdir -p "$resources/$(dirname "$file")"
      ditto "$base/payload/program/$file" "$resources/$file"
    done
    echo "Application backup: $backup"
  fi
  /bin/bash "$base/installer.sh" profile
  trap - ERR
  exit 0
fi

if [[ "$phase" = profile ]]; then
  [[ "$(id -u)" -ne 0 ]] || fail "Profile installation must not run as root"
  profile="$(validate_profile)"
  chrome="$profile/chrome"
  backups="$HOME/Library/Application Support/ZenForkBackups"
  mkdir -p "$backups" "$chrome"
  backup="$(mktemp -d "$backups/$kind.XXXXXXXX")"
  theme="$chrome/sine-mods/Nebula"
  profile_files=(user.js)
  if [[ "$kind" = nebula ]]; then
    profile_files+=(chrome/sine-mods/mods.json)
  fi
  for file in "${profile_files[@]}"; do
    if [[ -e "$profile/$file" ]]; then
      mkdir -p "$backup/$(dirname "$file")"
      cp -L "$profile/$file" "$backup/$file"
    fi
  done
  cp "$base/payload/source.json" "$backup/source.json"

  rollback_profile() {
    trap - ERR
    set +e
    for key in JS utils Nebula; do
      case "$key" in
        Nebula) destination="$theme" ;;
        *) destination="$chrome/$key" ;;
      esac
      if [[ -f "$backup/replaced-$key" ]]; then
        if [[ -e "$backup/$key" || -L "$backup/$key" ]]; then
          if [[ -e "$destination" || -L "$destination" ]]; then
            mv "$destination" "$backup/failed-$key" || continue
          fi
          mv "$backup/$key" "$destination"
        elif [[ ! -f "$backup/original-$key" && ( -e "$destination" || -L "$destination" ) ]]; then
          mv "$destination" "$backup/failed-$key"
        fi
      fi
    done
    for file in "${profile_files[@]}"; do
      if [[ -f "$backup/$file" ]]; then
        ditto "$backup/$file" "$profile/$file"
      elif [[ "$file" = user.js && -f "$profile/$file" ]]; then
        mv "$profile/$file" "$backup/failed-user.js"
      fi
    done
    echo "Installation failed. Profile backup: $backup" >&2
    exit 1
  }
  trap rollback_profile ERR

  replace_directory() {
    local staged="$1" destination="$2" key="$3"
    if [[ -e "$destination" || -L "$destination" ]]; then
      touch "$backup/original-$key"
    fi
    touch "$backup/replaced-$key"
    if [[ -f "$backup/original-$key" ]]; then
      mv "$destination" "$backup/$key"
    fi
    mv "$staged" "$destination"
  }

  if [[ "$kind" = sine ]]; then
    mkdir -p "$chrome/sine-mods"
    ditto "$base/payload/engine" "$backup/new-JS"
    ditto "$base/payload/profile/utils" "$backup/new-utils"
    replace_directory "$backup/new-JS" "$chrome/JS" JS
    replace_directory "$backup/new-utils" "$chrome/utils" utils
  else
    staged="$backup/new-Nebula"
    ditto "$base/payload/theme" "$staged"
    /usr/bin/tar -cf - -X "$base/theme-excludes" -C "$theme" . |
      /usr/bin/tar -xf - -C "$staged"
    while IFS= read -r relative; do
      relative="${relative#./}"
      [[ -f "$staged/$relative" && ! -L "$staged/$relative" ]] ||
        fail "The local theme merge replaced a package-owned file: $relative"
      cmp "$base/payload/theme/$relative" "$staged/$relative"
    done < "$base/theme-excludes"
    for file in nebula/config.css userChrome.css; do
      if [[ -f "$theme/$file" ]]; then
        cp -L "$theme/$file" "$staged/$file"
      fi
    done
    if [[ -f "$theme/userContent.css" ]]; then
      cp -L "$theme/userContent.css" "$backup/userContent.css"
    fi
    replace_directory "$staged" "$theme" Nebula
  fi
  /usr/bin/osascript -l JavaScript "$base/configure.jxa" \
    configure "$kind" "$HOME" "$backup" "$base/payload"
  cache="$HOME/Library/Caches/zen/Profiles/$(basename "$profile")/startupCache"
  if [[ -d "$cache" ]]; then
    mv "$cache" "$backup/startupCache-local"
  fi
  if [[ -d "$profile/startupCache" ]]; then
    mv "$profile/startupCache" "$backup/startupCache-profile"
  fi
  trap - ERR
  echo "Profile backup: $backup"
  exit 0
fi

[[ "$phase" = preinstall || "$phase" = postinstall ]] || fail "Invalid package phase"
[[ "${3:-/}" = / ]] || fail "Install only on the startup disk"
[[ "$(id -u)" = 0 ]] || fail "Run this package through macOS Installer"
user="$(stat -f %Su /dev/console)"
[[ "$user" != root && "$user" != loginwindow ]] || fail "Log into your Mac first"
home="$(dscl . -read "/Users/$user" NFSHomeDirectory)"
home="${home#NFSHomeDirectory: }"
[[ -d "$home" ]] || fail "Cannot locate the logged-in user's home directory"
if pgrep -x zen >/dev/null; then
  fail "Quit Zen completely, then run this installer again"
fi
app=/Applications/Zen.app
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
[[ "$bundle" = app.zen-browser.zen ]] || fail "Stable Zen is required at /Applications/Zen.app"
if [[ "$kind" = sine ]]; then
  [[ "$(stat -L -f %u "$app")" = "$(id -u "$user")" ]] || fail "Zen must be owned by the logged-in user"
fi
cd "$base"
shasum -a 256 -c payload.sha256 >/dev/null
work="$(mktemp -d /private/var/tmp/npv12-zen-pkg.XXXXXXXX)"
trap 'rm -rf "$work"' EXIT
ditto "$base" "$work"
chown -R root:wheel "$work"
chmod -R a+rX "$work"
base="$work"
sudo -u "$user" /usr/bin/env HOME="$home" \
  /bin/bash "$base/installer.sh" validate
[[ "$phase" = postinstall ]] || exit 0

sudo -u "$user" /usr/bin/env HOME="$home" /bin/bash "$base/installer.sh" install
