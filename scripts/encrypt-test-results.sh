#!/usr/bin/env bash
#
# Encrypts the results of the snapshot tests, which have the private assets in them, so that a workflow of this public
# repository can upload them as an artifact that only the owner can read.
#
#   scripts/encrypt-test-results.sh <results> <output>
#
# <results> is the directory of the results, and <output> is the file to write, an archive of the directory that is
# encrypted for the owner's GPG key. The public key is read from GitHub with `gh`, and must have the fingerprint below.
# The owner decrypts the archive with:
#
#   gpg --decrypt <output> | tar -x

set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: $0 <results> <output>" >&2
  exit 2
fi

owner="nnabeyang"
fingerprint="52D9AC382644D254D1C63890FA12BF659E2E20DA"

# A short path, because the sockets of GPG can't have a long one.
GNUPGHOME=$(mktemp -d /tmp/gnupg.XXXXXX)
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT

gh api "users/${owner}/gpg_keys" --jq '.[].raw_key' | gpg --batch --quiet --import
# The fingerprint decides the key, so it's trusted without the web of trust.
tar -c -C "$(dirname "$1")" "$(basename "$1")" \
  | gpg --batch --quiet --trust-model always --recipient "$fingerprint" --output "$2" --encrypt
