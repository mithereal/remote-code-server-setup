#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PPA_TARGET="${1:-ppa:mithereal/remote-code-server-setup}"
GPG_KEY="${2:-$(sed -n 's/^Maintainer:.*<\([^>]*\)>.*/\1/p' "${REPO_DIR}/debian/control")}"

PKG="$(dpkg-parsechangelog -l "${REPO_DIR}/debian/changelog" -S Source 2>/dev/null || awk '/^Source:/{print $2}' "${REPO_DIR}/debian/control")"
VER="$(head -n 1 "${REPO_DIR}/debian/changelog" | sed -E 's/^[^(]+\(([^)]+)\).*/\1/')"
UPSTREAM_VER="${VER%-*}"
STAGE="/tmp/ppa-build-${PKG}-${VER}"

echo "==> Building source package for ${PKG} (${VER}) -> ${PPA_TARGET}"
rm -rf "$STAGE"
mkdir -p "${STAGE}/${PKG}-${UPSTREAM_VER}"

# Copy working tree excluding .git and temporary artifacts
tar -C "$REPO_DIR" --exclude='.git' --exclude='*.deb' --exclude='*.tar.*' -cf - . | \
  tar -C "${STAGE}/${PKG}-${UPSTREAM_VER}" -xf -

echo "==> Running dpkg-buildpackage -S inside ephemeral Ubuntu 24.04 Podman container..."
podman run --rm \
  -v "${STAGE}:/build:Z" \
  -w "/build/${PKG}-${UPSTREAM_VER}" \
  docker.io/library/ubuntu:24.04 \
  bash -c "apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq debhelper dpkg-dev >/dev/null && dpkg-buildpackage -S -us -uc"

DSC_FILE="${STAGE}/${PKG}_${VER}.dsc"
CHANGES_FILE="${STAGE}/${PKG}_${VER}_source.changes"

if [[ ! -f "$DSC_FILE" || ! -f "$CHANGES_FILE" ]]; then
  echo "Error: Expected .dsc or _source.changes not found in ${STAGE}."
  exit 1
fi

echo "==> Signing .dsc and _source.changes with your host GPG key..."
gpg --local-user "$GPG_KEY" --clearsign --armor --output "${DSC_FILE}.asc" "$DSC_FILE"
mv "${DSC_FILE}.asc" "$DSC_FILE"
gpg --local-user "$GPG_KEY" --clearsign --armor --output "${CHANGES_FILE}.asc" "$CHANGES_FILE"
mv "${CHANGES_FILE}.asc" "$CHANGES_FILE"

echo "==> Exporting public key for dput signature verification..."
gpg --export "$GPG_KEY" > "${STAGE}/pub.gpg"

echo "==> Uploading signed source package to ${PPA_TARGET} via dput..."
podman run --rm \
  -v "${STAGE}:/build:Z" \
  -w /build \
  docker.io/library/ubuntu:24.04 \
  bash -c "apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq dput ca-certificates >/dev/null && gpg --import /build/pub.gpg && dput '${PPA_TARGET}' '${PKG}_${VER}_source.changes'"

rm -rf "$STAGE"
echo "==> Done! Launchpad will build ${PKG} (${VER}) and notify you by email."
