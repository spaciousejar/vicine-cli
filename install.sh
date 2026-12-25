#!/bin/sh
set -eu

REPO="spaciousejar/vicine-cli"
BIN="vicine"

os=$(uname -s)
arch=$(uname -m)

case "$os" in
  Linux)  os_tag="unknown-linux-musl" ;;
  Darwin) os_tag="apple-darwin" ;;
  *) echo "unsupported OS: $os" >&2; exit 1 ;;
esac

case "$arch" in
  x86_64|amd64)  arch_tag="x86_64" ;;
  aarch64|arm64) arch_tag="aarch64" ;;
  *) echo "unsupported arch: $arch" >&2; exit 1 ;;
esac

target="${arch_tag}-${os_tag}"
version="${VICINE_VERSION:-}"
if [ -z "$version" ]; then
  version=$(curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest" | sed 's#.*/##')
fi
case "$version" in
  v[0-9]*) ;;
  *) echo "could not determine a release version (got: ${version:-empty}); set VICINE_VERSION=vX.Y.Z" >&2; exit 1 ;;
esac

asset="${BIN}-${target}.tar.gz"
url="https://github.com/${REPO}/releases/download/${version}/${asset}"
dir="${INSTALL_DIR:-}"
if [ -z "$dir" ]; then
  [ -n "${HOME:-}" ] || { echo "HOME is not set; set INSTALL_DIR" >&2; exit 1; }
  dir="$HOME/.local/bin"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

echo "installing ${BIN} ${version} (${target}) to ${dir}"
curl -fsSL "$url" -o "$tmp/${asset}"
if curl -fsSL "$url.sha256" -o "$tmp/${asset}.sha256"; then
  if command -v sha256sum >/dev/null 2>&1; then
    (cd "$tmp" && sha256sum -c "${asset}.sha256")
  elif command -v shasum >/dev/null 2>&1; then
    (cd "$tmp" && shasum -a 256 -c "${asset}.sha256")
  else
    echo "no sha256 tool found; cannot verify download" >&2
    exit 1
  fi
else
  echo "warning: no checksum file for ${version}; skipping verification" >&2
fi
tar -C "$tmp" -xzf "$tmp/${asset}"
mkdir -p "$dir"
# install(1) is not POSIX; use cp+chmod.
cp "$tmp/$BIN" "$dir/$BIN"
chmod 755 "$dir/$BIN"
echo "installed $dir/$BIN"
case ":$PATH:" in *":$dir:"*) ;; *) echo "note: $dir is not in PATH" >&2 ;; esac
