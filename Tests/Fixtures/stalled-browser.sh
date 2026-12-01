#!/bin/sh
profile=''
for arg in "$@"; do
  case "$arg" in --user-data-dir=*) profile="${arg#--user-data-dir=}" ;; esac
done
[ -n "$profile" ] || exit 2
trap '' TERM
printf '%s\n' "$$" > "$profile/fixture.pid.tmp"
mv "$profile/fixture.pid.tmp" "$profile/fixture.pid"
exec /bin/sleep 60
