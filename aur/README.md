# AUR packages

Two packages, one per directory:

- `vicine/` - release package, built from the tagged source tarball.
- `vicine-git/` - VCS package, built from the master branch.

Each directory is its own AUR repository. To publish:

```sh
# from the package directory, e.g. aur/vicine
makepkg --printsrcinfo > .SRCINFO
makepkg -f                        # build and check locally

git clone ssh://aur@aur.archlinux.org/vicine.git /tmp/vicine-aur   # once
cp PKGBUILD .SRCINFO /tmp/vicine-aur/
cd /tmp/vicine-aur
git add . && git commit -m "upgpkg: vicine $(sed -n 's/^pkgver=//p' PKGBUILD)" && git push
```

The `vicine` package builds with `cargo fetch` in `prepare()` and
`cargo build --frozen` in `build()`, so the build works without network in a
clean chroot. Replace `sha256sums=('SKIP')` with `makepkg -g` output when the
release tag exists.
