#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PPA_TARGET="${1:-ppa:mithereal/remote-code-server-setup}"
GPG_KEY="${2:-$(sed -n 's/^Maintainer:.*<\([^>]*\)>.*/\1/p' "${REPO_DIR}/debian/control")}"

PKG="$(awk '/^Source:/{print $2}' "${REPO_DIR}/debian/control")"
VER="$(head -n 1 "${REPO_DIR}/debian/changelog" | sed -E 's/^[^(]+\(([^)]+)\).*/\1/')"
UPSTREAM_VER="${VER%-*}"
STAGE="/tmp/ppa-build-${PKG}-${VER}"

echo "==> Building source package for ${PKG} (${VER}) -> ${PPA_TARGET}"
rm -rf "$STAGE"
mkdir -p "${STAGE}/${PKG}-${UPSTREAM_VER}"

tar -C "$REPO_DIR" --exclude='.git' --exclude='*.deb' --exclude='*.tar.*' -cf - . | \
  tar -C "${STAGE}/${PKG}-${UPSTREAM_VER}" -xf -

echo "==> Exporting GPG signing key (${GPG_KEY}) into ephemeral staging keyring..."
gpg --export-secret-keys --armor "$GPG_KEY" > "${STAGE}/sec.asc"
gpg --export --armor "$GPG_KEY" > "${STAGE}/pub.asc"
chmod 600 "${STAGE}/sec.asc"

echo "==> Building, signing with debsign, and uploading to ${PPA_TARGET} inside Ubuntu 24.04 container..."
podman run --rm \
  -v "${STAGE}:/build:Z" \
  -w "/build/${PKG}-${UPSTREAM_VER}" \
  docker.io/library/ubuntu:24.04 \
  bash -c "
    set -euo pipefail
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq debhelper dpkg-dev devscripts dput ca-certificates >/dev/null
    export GNUPGHOME=/tmp/gnupg-ppa
    mkdir -p \"\$GNUPGHOME\" && chmod 700 \"\$GNUPGHOME\"
    gpg --batch --import /build/pub.asc /build/sec.asc
    dpkg-buildpackage -S -us -uc
    cd /build
    debsign -k '${GPG_KEY}' '${PKG}_${VER}_source.changes'
    dput '${PPA_TARGET}' '${PKG}_${VER}_source.changes'
  "

rm -rf "$STAGE"
echo "==> Done! Launchpad accepted the upload and will notify you by email once built."
