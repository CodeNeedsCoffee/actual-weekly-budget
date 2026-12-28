#!/bin/bash
# `login` opens Proton's own command line to sign in once; otherwise it serves IMAP on 8143 inside the Docker network.
# Proton Bridge itself listens only on loopback. The port for sending mail is deliberately not passed on.
set -euo pipefail
umask 077
export GNUPGHOME="$HOME/.gnupg" PASSWORD_STORE_DIR="$HOME/.password-store"
if [ ! -f "$PASSWORD_STORE_DIR/.gpg-id" ]; then
  mkdir -p "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key 'mail-bridge' default default never
  pass init "$(gpg --list-keys --with-colons | awk -F: '/^fpr/ {print $10; exit}')" >/dev/null
fi
# Without a working password store Proton Bridge would keep the session unencrypted, so stop instead.
if ! { echo ok | pass insert -m -f startup-check && [ "$(pass show startup-check)" = ok ] && pass rm -f startup-check; } >/dev/null 2>&1; then
  echo "The password store does not work, so Proton Bridge was not started." >&2
  exit 1
fi
if [ "${1:-}" = login ]; then exec protonmail-bridge --cli; fi
socat TCP-LISTEN:8143,fork,reuseaddr TCP:127.0.0.1:1143 &
exec protonmail-bridge --noninteractive
