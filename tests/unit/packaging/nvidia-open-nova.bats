#!/usr/bin/env bats

# nvidia-open-nova is built in the release beside the kernel it is for
# (.github/workflows/release.yml, its nvidia job): the job puts in that
# kernel's linux-nova-headers, from the kernel job's packages, and
# tools/build-package runs makepkg --syncdeps, which installs what the
# PKGBUILD's top-level depends and makedepends name before it builds, from
# the Arch snapshot. A package only Nova's packaging builds is in no
# repository the job has: only what the job puts in first is there.

load ../test_helper

PKGBUILD=$REPO_ROOT/packaging/nvidia-open-nova/PKGBUILD

setup() { setup_scratch; }

teardown() { teardown_scratch; }

# The packages each folder under packaging/ builds.
nova_built() {
  local pkgbuild
  for pkgbuild in "$REPO_ROOT"/packaging/*/PKGBUILD; do
    (cd "$(dirname "$pkgbuild")" && env -i PATH="$PATH" CARCH=x86_64 bash -c 'source ./PKGBUILD >/dev/null 2>&1; printf "%s\n" "${pkgname[@]}"')
  done
}

# The PKGBUILD's top-level depends and makedepends, as makepkg reads them
# before it builds, or a variable it sets.
recipe() { # expression
  (cd "$(dirname "$PKGBUILD")" && env -i PATH="$PATH" CARCH=x86_64 bash -c "source ./PKGBUILD >/dev/null 2>&1; $1")
}

# The packages the release's nvidia job puts in with pacman -U before it
# builds nvidia-open-nova: out/<folder>/<name>-*.pkg.tar.zst.
installed_first() {
  awk '/^  nvidia:$/ { on = 1; next } on && /^  [a-z][a-z0-9-]*:$/ { exit }
    on && /tools\/build-package packaging\/nvidia-open-nova/ { exit } on && /pacman -U/' \
    "$REPO_ROOT/.github/workflows/release.yml" |
    grep -oE 'out/[a-z]+/[a-z0-9-]+-\*\.pkg\.tar\.zst' | sed -E 's|^out/[a-z]+/||; s|-\*\.pkg\.tar\.zst$||'
}

@test "what makepkg installs before nvidia-open-nova's build is Arch's, or put in first by the release's nvidia job" {
  local ours first dep name missing=()
  grep -q 'tools/build-package packaging/nvidia-open-nova' "$REPO_ROOT/.github/workflows/release.yml"
  first=$(installed_first)
  [ "$first" = linux-nova-headers ]
  ours=$(nova_built)
  grep -qx linux-nova <<<"$ours"
  while read -r dep; do
    name=${dep%%[<>=]*}
    grep -qxF -- "$name" <<<"$ours" || continue
    grep -qxF -- "$name" <<<"$first" || missing+=("$dep")
  done < <(recipe 'printf "%s\n" "${depends[@]}" "${makedepends[@]}"')
  [ "${#missing[@]}" -eq 0 ] || {
    printf "%s: only Nova builds it, and the release's nvidia job does not put it in first\n" "${missing[@]}"
    false
  }
}

# The package itself depends on exactly the kernel its modules are for: the
# package version its pkgver names, which package() sets.
@test "nvidia-open-nova depends on the linux-nova package version its pkgver names" {
  sed 's/^pkgver=.*/pkgver=620.73.04_7.4.arch2_3/' "$PKGBUILD" >"$SCRATCH/PKGBUILD"
  PKGBUILD=$SCRATCH/PKGBUILD
  [ "$(recipe 'echo "$_kernel"')" = 7.4.arch2-3 ]
  sed -n '/^package() {$/,/^}$/p' "$PKGBUILD" | grep -qF 'depends=("linux-nova=$_kernel" '
}

# The patches makepkg applies are the files here its checksums name: one
# changed without its sum fails the release's build at its first step.
@test "each source of nvidia-open-nova is the file its checksum names" {
  local sums
  sums=$(recipe 'for i in "${!source[@]}"; do echo "${sha256sums[$i]}  ${source[$i]}"; done')
  [ -n "$sums" ]
  (cd "$(dirname "$PKGBUILD")" && sha256sum --quiet -c <<<"$sums")
}

# nvidia-drm's handling of a display's change, as NVIDIA ships it: the DRM
# mode lock taken around the encoder's lookup. Its kthread delivers every flip
# event too, so a modeset waited out its 3 s timeout behind it (prepare()).
upstream_display_change() {
  cat <<'C'
void nv_drm_handle_display_change(struct nv_drm_device *nv_dev,
                                  NvKmsKapiDisplay hDisplay)
{
    struct drm_device *dev = nv_dev->dev;
    struct nv_drm_encoder *nv_encoder = NULL;

    mutex_lock(&dev->mode_config.mutex);

    nv_encoder = get_nv_encoder_from_nvkms_display(dev, hDisplay);

    mutex_unlock(&dev->mode_config.mutex);

    if (nv_encoder == NULL) {
        return;
    }

    nv_drm_connector_mark_connection_status_dirty(nv_encoder->nv_connector);

    schedule_delayed_work(&nv_dev->hotplug_event_work, 0);
}
C
}

@test "the modules are built from nvidia-open-dkms's source with a display's change handed over without the mode lock" {
  local tree=$SCRATCH/usr/src/nvidia-620.85.02 srcdir=$SCRATCH/src
  mkdir -p "$tree/kernel-open/nvidia-drm" "$srcdir"
  upstream_display_change >"$tree/kernel-open/nvidia-drm/nvidia-drm-encoder.c"
  cp "$(dirname "$PKGBUILD")"/*.patch "$srcdir/"
  sed "s|/usr/src/|$SCRATCH/usr/src/|; s/^pkgver=.*/pkgver=620.85.02_7.3.6.arch1_2/" "$PKGBUILD" >"$SCRATCH/PKGBUILD"
  (cd "$SCRATCH" && env -i PATH="$PATH" srcdir="$srcdir" bash -ec 'source ./PKGBUILD >/dev/null; prepare >/dev/null')
  run sed -n '/^void nv_drm_handle_display_change/,/^}/p' "$srcdir/nvidia-620.85.02/kernel-open/nvidia-drm/nvidia-drm-encoder.c"
  [[ $output == *'nv_encoder = get_nv_encoder_from_nvkms_display(dev, hDisplay);'* ]]
  [[ $output != *mutex_lock* && $output != *mutex_unlock* ]]
  # NVIDIA's own copy is left as it was, and dkms builds the patched one.
  grep -q 'mutex_lock(&dev->mode_config.mutex);' "$tree/kernel-open/nvidia-drm/nvidia-drm-encoder.c"
  sed -n '/^build() {$/,/^}$/p' "$PKGBUILD" | grep -qF 'fakeroot dkms build --dkmstree "${srcdir}" --sourcetree "${srcdir}" -m nvidia/${_nvidia} -k ${_kernver}'
}

# pacman installs a build only under a newer version: one with the recipe
# changed, for the NVIDIA and kernel systems have, needs the higher pkgrel
# the recipe gives it, and the release keeps (docs/packaging.md).
@test "the release writes nvidia-open-nova's pkgver and keeps the recipe's pkgrel" {
  local line
  line=$(awk '/^  nvidia:$/ { on = 1; next } on && /^  [a-z][a-z0-9-]*:$/ { exit } on && /sed -i .*packaging\/nvidia-open-nova\/PKGBUILD/' \
    "$REPO_ROOT/.github/workflows/release.yml")
  [[ $line == *'s/^pkgver=.*/pkgver=${nvidia}_${kernel//-/_}/'* ]]
  [[ $line != *pkgrel* ]]
  [ "$(recipe 'echo "$pkgrel"')" -ge 2 ]
}
