#!/bin/sh
# Installs obentou, updates it when there is something newer, and otherwise changes nothing:
#
#   curl -fsSL https://raw.githubusercontent.com/kaiquekandykoga/obentou/master/install.sh | sh
#
# OBENTOU_REF   a branch, tag or commit to install instead of master
# OBENTOU_RUBY  the Ruby to use instead of the first one that fits
#
# Everything is a function and starts with the last line: half a download does nothing.

set -eu

REPOSITORY=https://github.com/kaiquekandykoga/obentou
IDENTIFIER=io.github.kaiquekandykoga.obentou
MARKER="Written by the installer of obentou, which replaces this file."
BREW_LIBRARIES="sdl2 freetype harfbuzz sdl2_image"

main() {
  work=''
  staging=''
  command_draft=''
  trap cleanup EXIT
  trap 'exit 1' HUP INT TERM

  find_system
  choose_places
  refuse_foreign_files
  find_ruby
  download
  find_installed
  find_missing_libraries
  if current; then
    say "obentou $(release "$version" "$commit") is up to date."
  else
    require_libraries
    prepare
    install_files
    summarize
  fi
  explain_path
}

say() { printf '%s\n' "$*"; }

fail() {
  printf 'obentou: %s\n' "$*" >&2
  exit 1
}

exists() { [ -e "$1" ] || [ -L "$1" ]; }
has() { command -v "$1" >/dev/null 2>&1; }

cleanup() {
  if [ -n "$staging" ]; then
    # Something stopped the exchange halfway: the old version comes back.
    if exists "$staging/old" && ! exists "$target" && ! mv "$staging/old" "$target"; then
      say "obentou: the old version is in $staging/old" >&2
    else
      rm -rf "$staging"
    fi
  fi
  if [ -n "$command_draft" ]; then rm -f "$command_draft"; fi
  if [ -n "$work" ]; then rm -rf "$work"; fi
}

# --- Where things go ---

find_system() {
  kernel=$(uname -s)
  case $kernel in
    Darwin) system=macos ;;
    Linux) system=linux ;;
    *BSD | DragonFly) system=bsd ;;
    *) fail "$kernel is not supported, only macOS, Linux and BSD" ;;
  esac
}

choose_places() {
  [ -n "${HOME:-}" ] || fail "HOME is not set"
  command_directory=$HOME/.local/bin
  command=$command_directory/obentou

  if [ "$system" = macos ]; then
    choose_applications
    target=$applications/Obentou.app
    program=$target/Contents/Resources/obentou
    link=$target/Contents/MacOS/Obentou
  else
    # A relative path is not valid here, and has to be ignored.
    case ${XDG_DATA_HOME:-} in
      /*) data=$XDG_DATA_HOME ;;
      *) data=$HOME/.local/share ;;
    esac
    target=$data/obentou
    program=$target
    desktop_entry=$data/applications/obentou.desktop
    icon=$data/icons/hicolor/scalable/apps/obentou.svg
  fi
}

choose_applications() {
  applications=${OBENTOU_APPLICATIONS:-/Applications}
  case $applications in
    /*) ;;
    *) applications=$PWD/$applications ;;
  esac
  if [ -z "${OBENTOU_APPLICATIONS:-}" ] && [ ! -w "$applications" ]; then
    applications=$HOME/Applications
    say "You cannot write to /Applications: the app goes to $applications."
  fi
}

refuse_foreign_files() {
  if exists "$command" && ! grep -qF "$MARKER" "$command" 2>/dev/null; then
    fail "$command is not from this installer: move it away first"
  fi
  if exists "$target" && ! ours; then
    fail "$target is not from this installer: move it away first"
  fi
}

ours() {
  if [ "$system" = macos ]; then
    grep -qF "<string>$IDENTIFIER</string>" "$target/Contents/Info.plist" 2>/dev/null
  else
    # Somebody can work in a clone of the repository.
    [ ! -e "$target/.git" ] && grep -qF Obentou::Cli "$target/bin/obentou" 2>/dev/null
  fi
}

# --- Ruby ---

find_ruby() {
  if [ -n "${OBENTOU_RUBY:-}" ]; then
    use_ruby "$OBENTOU_RUBY" || fail "OBENTOU_RUBY=$OBENTOU_RUBY is not Ruby 3.3 or newer with fiddle"
    return
  fi
  if search_ruby; then return; fi

  if homebrew; then
    say "Installing Ruby with Homebrew..."
    brew install ruby </dev/null || fail "Homebrew could not install Ruby"
    if search_ruby; then return; fi
  fi
  fail "Ruby 3.3 or newer with fiddle is needed. $(ruby_advice)"
}

homebrew() { [ "$system" = macos ] && has brew; }

search_ruby() {
  if use_ruby ruby; then return; fi
  if [ "$system" = macos ]; then
    # Homebrew does not link its Ruby into PATH.
    for candidate in /opt/homebrew/opt/ruby/bin/ruby /usr/local/opt/ruby/bin/ruby; do
      if use_ruby "$candidate"; then return; fi
    done
  fi
  for version in 4.1 4.0 3.4 3.3; do
    short=$(printf '%s' "$version" | tr -d .)
    for candidate in "ruby$version" "ruby$short" "ruby.ruby$version"; do
      if use_ruby "$candidate"; then return; fi
    done
    if [ "$system" = macos ] && use_ruby "/opt/local/bin/ruby$version"; then return; fi
  done
  return 1
}

# Sets ruby when this one fits.
use_ruby() {
  found=$(command -v "$1") || return 1
  case $found in
    /*) ;;
    *) found=$PWD/$found ;;
  esac
  # At home, no .ruby-version of a project has a say. The path is the one of the program itself: a shim of rbenv or asdf
  # chooses again each time.
  found=$(cd "$HOME" && "$found" -e '
    exit 1 if (RUBY_VERSION.split(".").map { |part| part.to_i } <=> [3, 3]) < 0
    require "fiddle"
    require "rbconfig"
    print RbConfig.ruby
  ' </dev/null 2>/dev/null) || return 1

  # The directory of a version is gone after the next "brew upgrade", but this link stays.
  stable=$(printf '%s' "$found" | sed 's|/Cellar/\([^/]*\)/[^/]*/|/opt/\1/|')
  if [ -x "$stable" ]; then found=$stable; fi
  [ -x "$found" ] || return 1
  ruby=$found
}

ruby_advice() {
  if [ "$system" != macos ]; then
    say "Install it with the package manager of your system, and run this again."
  elif has port; then
    say "Install it and run this again: sudo port install ruby40"
  else
    say "Install Homebrew from https://brew.sh and run this again: it then installs Ruby by itself."
  fi
}

# --- The program ---

download() {
  has curl || fail "curl is needed"
  url=${OBENTOU_ARCHIVE:-$REPOSITORY/archive/${OBENTOU_REF:-master}.tar.gz}
  work=$(mktemp -d "${TMPDIR:-/tmp}/obentou.XXXXXXXXXX")
  mkdir "$work/source"

  say "Downloading $url"
  curl -fsSL -o "$work/archive.tar.gz" "$url" </dev/null || fail "cannot download $url"
  tar -xzf "$work/archive.tar.gz" -C "$work/source" || fail "$url is not a complete archive"

  # Some versions of tar write the comment of git as a file beside the directory.
  set -- "$work"/source/*/
  source=${1%/}
  for file in bin/obentou lib/obentou/version.rb examples README.md LICENSE assets/obentou.icns assets/obentou.svg; do
    [ -e "$source/$file" ] || fail "$url has no $file: this version cannot be installed"
  done
  version=$(version_in "$source") || fail "$url has no version"
  commit=$(archive_commit 2>/dev/null) || commit=''
}

# Fails when there is none.
version_in() { sed -n 's/^ *VERSION = "\([0-9A-Za-z.]*\)"$/\1/p' "$1/lib/obentou/version.rb" | grep .; }

# git writes the commit into a comment, which is the first entry of the archive (type g).
archive_commit() {
  "$ruby" -e '
    require "zlib"
    start = Zlib::GzipReader.open(ARGV[0]) { |file| file.read(1024) }
    print start[512..][/\A\d+ comment=(\h{64}|\h{40})\n/, 1] if start[156] == "g"
  ' "$work/archive.tar.gz" </dev/null
}

# --- What is installed ---

find_installed() {
  installed_version=''
  installed_commit=''
  if exists "$target"; then
    installed_version=$(version_in "$program" 2>/dev/null) || installed_version="a broken version"
    installed_commit=$(cat "$program/commit" 2>/dev/null) || installed_commit=''
  fi
}

# Only when nothing has to be repaired. The command starts the program with the Ruby that was found.
current() {
  [ -n "$commit" ] && [ "$commit" = "$installed_commit" ] && ! required_missing && complete &&
    [ -x "$command" ] && [ "$(cat "$command")" = "$(command_text)" ] &&
    "$command" --version </dev/null >/dev/null 2>&1
}

complete() {
  if [ "$system" = macos ]; then
    [ -x "$target/Contents/MacOS/launch" ] && [ "$(readlink "$link")" = "$ruby" ]
  else
    [ -e "$desktop_entry" ] && [ -e "$icon" ]
  fi
}

# A version with the start of its commit, when that is known.
release() {
  if [ -n "$2" ]; then printf '%s (%.7s)' "$1" "$2"; else printf '%s' "$1"; fi
}

# --- System libraries ---

require_libraries() {
  if required_missing && homebrew; then
    say "Installing libraries with Homebrew..."
    # shellcheck disable=SC2086 # One word for each package.
    brew install $BREW_LIBRARIES </dev/null || fail "Homebrew could not install $BREW_LIBRARIES"
    find_missing_libraries
  fi
  if required_missing; then
    fail "SDL2 and FreeType are needed. Missing: ${missing% }. $(library_advice)"
  fi
  if [ -n "$missing" ]; then
    say "Optional libraries are missing: ${missing% }. $(library_advice)"
  fi
}

# The names, each with a space behind it.
find_missing_libraries() {
  missing=$("$ruby" -e '
    require ARGV[0]
    native = Obentou::Native
    libraries = { "SDL2" => native::Sdl, "FreeType" => native::FreeType,
                  "HarfBuzz" => native::HarfBuzz, "SDL2_image" => native::SdlImage }
    libraries.each do |name, library|
      library::LIBRARY.open
    rescue native::MissingLibrary
      print name, " "
    end
  ' "$source/lib/obentou" </dev/null) || fail "cannot look for the libraries with $ruby"
}

required_missing() {
  case $missing in
    *"SDL2 "* | *"FreeType "*) return 0 ;;
    *) return 1 ;;
  esac
}

library_advice() {
  packages=$(library_command)
  if [ -n "$packages" ]; then
    say "Install them with: $packages"
  else
    say "Install them with the package manager of your system."
  fi
}

library_command() {
  case $kernel in
    Darwin)
      if has brew; then
        say "brew install $BREW_LIBRARIES"
      elif has port; then
        say "sudo port install libsdl2 freetype harfbuzz libsdl2_image"
      else
        say "brew install $BREW_LIBRARIES (Homebrew is at https://brew.sh)"
      fi
      ;;
    FreeBSD) say "sudo pkg install sdl2 freetype2 harfbuzz sdl2_image" ;;
    OpenBSD) say "doas pkg_add sdl2 harfbuzz sdl2-image" ;;
    NetBSD) say "sudo pkgin install SDL2 freetype2 harfbuzz SDL2_image" ;;
    DragonFly) say "sudo pkg install sdl2 freetype2 harfbuzz" ;;
    Linux)
      if has apt-get; then
        say "sudo apt-get install libsdl2-2.0-0 libfreetype6 libharfbuzz0b libsdl2-image-2.0-0"
      elif has dnf; then
        say "sudo dnf install SDL2 freetype harfbuzz SDL2_image"
      elif has pacman; then
        say "sudo pacman -S sdl2 freetype2 harfbuzz sdl2_image"
      elif has zypper; then
        say "sudo zypper install libSDL2-2_0-0 libfreetype6 libharfbuzz0 libSDL2_image-2_0-0"
      fi
      ;;
  esac
}

# --- Installing ---

# Builds everything beside its place, so that only renaming is left.
prepare() {
  make_directory "$command_directory"
  make_directory "$(dirname "$target")"
  staging=$(mktemp -d "$(dirname "$target")/.obentou.XXXXXXXXXX") || fail "cannot write to $(dirname "$target")"
  command_draft=$(mktemp "$command_directory/.obentou.XXXXXXXXXX") || fail "cannot write to $command_directory"
  mkdir "$staging/new"

  if [ "$system" = macos ]; then
    build_app "$staging/new/Contents"
    try "$staging/new/Contents/MacOS/Obentou" "$staging/new/Contents/Resources/obentou"
  else
    make_directory "$(dirname "$desktop_entry")"
    make_directory "$(dirname "$icon")"
    copy_program "$staging/new"
    try "$ruby" "$staging/new"
  fi
  command_text >"$command_draft"
  chmod 755 "$command_draft"
}

make_directory() { mkdir -p "$1" || fail "cannot create $1"; }

copy_program() {
  for file in lib bin examples README.md LICENSE; do
    cp -R "$source/$file" "$1/$file"
  done
  chmod 755 "$1/bin/obentou"
  if [ -n "$commit" ]; then say "$commit" >"$1/commit"; fi
}

try() {
  "$1" "$2/bin/obentou" --version </dev/null >/dev/null || fail "the new version does not start with $ruby"
}

build_app() {
  mkdir -p "$1/MacOS" "$1/Resources/obentou"
  copy_program "$1/Resources/obentou"
  cp "$source/assets/obentou.icns" "$1/Resources/obentou.icns"
  # macOS finds the app of a process by the path that started it. Through this link, Ruby has the name, the icon and the
  # permissions of Obentou. Started by its own path, it is only "ruby".
  ln -s "$ruby" "$1/MacOS/Obentou"
  write_plist >"$1/Info.plist"
  write_launcher >"$1/MacOS/launch"
  chmod 755 "$1/MacOS/launch"
}

# Without LSArchitecturePriority, macOS can ask for Rosetta, as it does not know what a script needs.
write_plist() {
  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Obentou</string>
  <key>CFBundleDisplayName</key>
  <string>Obentou</string>
  <key>CFBundleIdentifier</key>
  <string>$IDENTIFIER</string>
  <key>CFBundleExecutable</key>
  <string>launch</string>
  <key>CFBundleIconFile</key>
  <string>obentou</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$version</string>
  <key>CFBundleVersion</key>
  <string>$version</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>LSArchitecturePriority</key>
  <array>
    <string>arm64</string>
    <string>x86_64</string>
  </array>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>A program running in Obentou wants to control another app.</string>
  <key>NSCameraUsageDescription</key>
  <string>A program running in Obentou wants to use the camera.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>A program running in Obentou wants to use the microphone.</string>
  <key>NSDesktopFolderUsageDescription</key>
  <string>A program running in Obentou wants to use files on the desktop.</string>
  <key>NSDocumentsFolderUsageDescription</key>
  <string>A program running in Obentou wants to use your documents.</string>
  <key>NSDownloadsFolderUsageDescription</key>
  <string>A program running in Obentou wants to use your downloads.</string>
</dict>
</plist>
PLIST
}

write_launcher() {
  cat <<'LAUNCHER'
#!/bin/sh
# Finder starts apps in /, without a locale and without a place for messages.
contents=$(cd "$(dirname "$0")/.." && pwd) || exit 1
ruby=$contents/MacOS/Obentou
logs=$HOME/Library/Logs

if [ ! -x "$ruby" ]; then
  osascript -e 'display dialog "The Ruby that Obentou uses is gone. Run the installer again to choose another one." with title "Obentou" buttons {"OK"} default button "OK" with icon stop' >/dev/null
  exit 1
fi

cd "$HOME" || exit 1
mkdir -p "$logs"
exec "$ruby" -E UTF-8 "$contents/Resources/obentou/bin/obentou" "$@" >"$logs/obentou.log" 2>&1
LAUNCHER
}

command_text() {
  if [ "$system" = macos ]; then starter=$link; else starter=$ruby; fi
  printf '#!/bin/sh\n# %s\n' "$MARKER"
  printf 'exec %s %s "$@"\n' "$(shell_quoted "$starter")" "$(shell_quoted "$program/bin/obentou")"
}

shell_quoted() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

install_files() {
  if exists "$target"; then
    mv "$target" "$staging/old" || fail "cannot replace $target"
  fi
  mv "$staging/new" "$target" || fail "cannot install $target"
  mv -f "$command_draft" "$command" || fail "cannot install $command"

  if [ "$system" = macos ]; then
    register_app
  else
    cp "$source/assets/obentou.svg" "$icon"
    write_desktop_entry >"$desktop_entry"
  fi
}

# Finder and Spotlight then know the app at once.
register_app() {
  lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  if [ -z "${OBENTOU_APPLICATIONS:-}" ] && [ -x "$lsregister" ]; then
    "$lsregister" -f "$target" >/dev/null 2>&1 || :
  fi
}

write_desktop_entry() {
  cat <<ENTRY
[Desktop Entry]
Type=Application
Name=Obentou
Comment=A terminal emulator in Ruby
Exec=$(desktop_quoted "$command")
Icon=obentou
Terminal=false
Categories=System;TerminalEmulator;
ENTRY
}

# Quoted for the command line, then for a value of the file, and % begins a field.
desktop_quoted() {
  printf '"%s"' "$(printf '%s' "$1" | sed -e 's/[\\"$`]/\\&/g' -e 's/\\/\\\\/g' -e 's/%/%%/g')"
}

summarize() {
  new=$(release "$version" "$commit")
  old=$(release "$installed_version" "$installed_commit")
  say ""
  if [ -z "$installed_version" ]; then
    say "obentou $new is installed."
  elif same_release; then
    say "obentou $new is installed again."
  else
    say "obentou is updated from $old to $new."
  fi
  if [ "$system" = macos ]; then say "  App:     $target"; else say "  Program: $target"; fi
  say "  Command: $command"
  if [ -n "$installed_version" ]; then
    say "An Obentou that is open has to be restarted to use the new version."
  fi
}

# Without commits, only the versions tell.
same_release() {
  [ "$commit" = "$installed_commit" ] && { [ -n "$commit" ] || [ "$version" = "$installed_version" ]; }
}

explain_path() {
  case :$PATH: in
    *":$command_directory:"*) ;;
    *)
      say ""
      say "The command is not in your PATH. Add this line to the startup file of your shell, such as ~/.zshrc:"
      # shellcheck disable=SC2016 # The shell of the user expands it.
      say '  export PATH="$HOME/.local/bin:$PATH"'
      ;;
  esac
}

main "$@"
