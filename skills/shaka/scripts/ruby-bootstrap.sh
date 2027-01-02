# Shared POSIX Ruby selection and UTF-8 locale fallback for Shaka's Unix launchers.
# Sourced by skills/shaka/scripts/shaka and skills/shaka/scripts/cursor-usage-hook after
# resolving $scripts. Uses only shell builtins so a project's PATH cannot substitute a command.

ruby=${SHAKA_RUBY:-}
package=$(CDPATH='' cd -P -- "$scripts/../../.." && pwd -P)
# Dedicated checkouts keep their Ruby record outside tracked files.
if [ -z "$ruby" ] && [ -f "$package/.git/shaka-install.json" ]; then
  if [ -f "$package/.git/shaka-ruby" ]; then
    IFS= read -r ruby < "$package/.git/shaka-ruby" || true
  fi
  if [ ! -x "$ruby" ]; then
    # Quote the command with builtins only, escaping any apostrophe in the path.
    rest="$package/bin/install" command=
    while case $rest in *\'*) true ;; *) false ;; esac; do
      command="$command${rest%%\'*}'\\''"
      rest=${rest#*\'}
    done
    printf "%s %s\n" "Shaka's installation Ruby is unavailable. Found: ${ruby:-no Ruby}, recorded in $package/.git/shaka-ruby." \
      "If a terminal sandbox blocks Rubies under \$HOME, retry outside the sandbox or allow the Ruby path. Otherwise reinstall with Ruby 3.4 or newer; it keeps the registered skills. Next: '$command$rest'" >&2
    exit 1
  fi
fi

# An installed package never falls back to PATH: that would be the project's Ruby.
if [ -z "$ruby" ] && [ -f "$package/.shaka-install.json" ]; then
  if [ -f "$package/../.shaka-ruby" ]; then
    IFS= read -r ruby < "$package/../.shaka-ruby" || true
  fi
  if [ ! -x "$ruby" ]; then
    echo "Shaka cannot run the Ruby it was installed with (${ruby:-no record found})." \
      "Rerun bin/install with Ruby 3.4, set SHAKA_RUBY to a Ruby 3.4 interpreter, or run outside a terminal sandbox that blocks that Ruby." >&2
    exit 1
  fi
fi

# Without a locale, the helper and the Ruby, git and gh commands it starts read text as
# US-ASCII and fail on UTF-8. Only then set LANG; those commands inherit it, as does the agent
# `shaka work` starts. A chosen locale, even C, is kept. Older macOS lacks C.UTF-8 among the
# locales in /usr/share/locale, so it gets en_US.UTF-8.
if [ -z "${LC_ALL:-}${LC_CTYPE:-}${LANG:-}" ]; then
  LANG=C.UTF-8
  if [ -d /usr/share/locale/en_US.UTF-8 ] && [ ! -d /usr/share/locale/C.UTF-8 ]; then
    LANG=en_US.UTF-8
  fi
  export LANG
fi
