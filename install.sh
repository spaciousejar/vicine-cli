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

url="https://github.com/${REPO}/releases/download/${version}/${BIN}-${target}.tar.gz"
dir="${INSTALL_DIR:-}"
if [ -z "$dir" ]; then
  [ -n "${HOME:-}" ] || { echo "HOME is not set; set INSTALL_DIR" >&2; exit 1; }
  dir="$HOME/.local/bin"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

echo "installing ${BIN} ${version} (${target}) to ${dir}"
curl -fsSL "$url" -o "$tmp/${BIN}.tar.gz"
tar -C "$tmp" -xzf "$tmp/${BIN}.tar.gz"
mkdir -p "$dir"
# install(1) is not POSIX; use cp+chmod.
cp "$tmp/$BIN" "$dir/$BIN"
chmod 755 "$dir/$BIN"
echo "installed $dir/$BIN"
case ":$PATH:" in *":$dir:"*) ;; *) echo "note: $dir is not in PATH" >&2 ;; esac
