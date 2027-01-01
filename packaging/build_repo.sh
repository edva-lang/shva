#!/usr/bin/env bash
set -euo pipefail

# Add shva packages into the shared GPG-signed APT, RPM, and Arch Linux repositories
# hosted at https://edva.dev/packages (alongside edva packages).
# Usage:
#   packaging/build_repo.sh --dist <dir> --repo-dir <dir> [--keep 5] [--base-url https://edva.dev/packages] [--gpg-key <id>] [--skip-arch-db]

DIST_DIR=""
REPO_DIR=""
KEEP=5
BASE_URL="https://edva.dev/packages"
GPG_KEY=""
SKIP_ARCH_DB=0
PASSPHRASE="${REPO_GPG_PASSPHRASE:-}"

while [ $# -gt 0 ]; do
  case "$1" in
    --dist)         DIST_DIR="$2"; shift 2 ;;
    --repo-dir)     REPO_DIR="$2"; shift 2 ;;
    --keep)         KEEP="$2"; shift 2 ;;
    --base-url)     BASE_URL="${2%/}"; shift 2 ;;
    --gpg-key)      GPG_KEY="$2"; shift 2 ;;
    --skip-arch-db) SKIP_ARCH_DB=1; shift ;;
    -h|--help)
      sed -n '3,7p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [ -z "${DIST_DIR}" ] || [ -z "${REPO_DIR}" ]; then
  echo "ERROR: --dist and --repo-dir are required" >&2
  exit 1
fi
if [ ! -d "${DIST_DIR}" ]; then
  echo "ERROR: --dist directory not found: ${DIST_DIR}" >&2
  exit 1
fi

GPG_COMMON=(gpg --batch --yes --pinentry-mode loopback)
if [ -n "${PASSPHRASE}" ]; then
  GPG_COMMON+=(--passphrase "${PASSPHRASE}")
fi
if [ -n "${GPG_KEY}" ]; then
  GPG_SIGN_KEY=(--local-user "${GPG_KEY}")
  GPG_EXPORT_KEY=("${GPG_KEY}")
else
  GPG_SIGN_KEY=()
  GPG_EXPORT_KEY=()
fi

prune_old() {
  # prune_old <glob_dir> <pattern> <keep>
  local dir="$1"
  local pat="$2"
  local keep="$3"
  local files count remove_count i

  mapfile -t files < <(find "${dir}" -maxdepth 1 -type f -name "${pat}" -printf '%f\n' | sort -V)
  count="${#files[@]}"
  if [ "${count}" -le "${keep}" ]; then
    return 0
  fi
  remove_count=$((count - keep))
  for ((i = 0; i < remove_count; i++)); do
    echo "Pruning old package: ${dir}/${files[$i]}"
    rm -f "${dir}/${files[$i]}" "${dir}/${files[$i]}.sig"
  done
}

mkdir -p \
  "${REPO_DIR}/apt/pool/main/s/shva" \
  "${REPO_DIR}/apt/dists/stable/main/binary-amd64" \
  "${REPO_DIR}/apt/dists/stable/main/binary-arm64" \
  "${REPO_DIR}/rpm/x86_64" \
  "${REPO_DIR}/rpm/aarch64" \
  "${REPO_DIR}/arch/x86_64" \
  "${REPO_DIR}/arch/aarch64"

echo "==> Exporting public GPG key..."
gpg --batch --yes --armor --export "${GPG_EXPORT_KEY[@]}" > "${REPO_DIR}/key.asc"
if [ ! -s "${REPO_DIR}/key.asc" ]; then
  echo "ERROR: exported key.asc is empty (check GPG keyring / --gpg-key)" >&2
  exit 1
fi
gpg --batch --yes --dearmor -o "${REPO_DIR}/edva.gpg" "${REPO_DIR}/key.asc"

# ---------------------------------------------------------------------------
# APT (.deb)
# ---------------------------------------------------------------------------
echo "==> Updating APT repository..."
shopt -s nullglob
for f in "${DIST_DIR}"/shva_*.deb; do
  cp -f "${f}" "${REPO_DIR}/apt/pool/main/s/shva/"
done
shopt -u nullglob

prune_old "${REPO_DIR}/apt/pool/main/s/shva" "shva_*_amd64.deb" "${KEEP}"
prune_old "${REPO_DIR}/apt/pool/main/s/shva" "shva_*_arm64.deb" "${KEEP}"

(
  cd "${REPO_DIR}/apt"
  for arch in amd64 arm64; do
    pkg_dir="dists/stable/main/binary-${arch}"
    dpkg-scanpackages --multiversion --arch "${arch}" pool /dev/null > "${pkg_dir}/Packages"
    gzip -9c "${pkg_dir}/Packages" > "${pkg_dir}/Packages.gz"
  done
  apt-ftparchive \
    -o APT::FTPArchive::Release::Origin="Edva" \
    -o APT::FTPArchive::Release::Label="Edva" \
    -o APT::FTPArchive::Release::Suite="stable" \
    -o APT::FTPArchive::Release::Codename="stable" \
    -o APT::FTPArchive::Release::Architectures="amd64 arm64" \
    -o APT::FTPArchive::Release::Components="main" \
    -o APT::FTPArchive::Release::Description="Edva programming language packages" \
    release dists/stable > dists/stable/Release.tmp
  mv -f dists/stable/Release.tmp dists/stable/Release
)

"${GPG_COMMON[@]}" "${GPG_SIGN_KEY[@]}" --armor --detach-sign \
  -o "${REPO_DIR}/apt/dists/stable/Release.gpg" \
  "${REPO_DIR}/apt/dists/stable/Release"
"${GPG_COMMON[@]}" "${GPG_SIGN_KEY[@]}" --clearsign \
  -o "${REPO_DIR}/apt/dists/stable/InRelease" \
  "${REPO_DIR}/apt/dists/stable/Release"

# ---------------------------------------------------------------------------
# RPM (.rpm)
# ---------------------------------------------------------------------------
echo "==> Updating RPM repository..."
shopt -s nullglob
for f in "${DIST_DIR}"/shva-*.x86_64.rpm; do
  cp -f "${f}" "${REPO_DIR}/rpm/x86_64/"
done
for f in "${DIST_DIR}"/shva-*.aarch64.rpm; do
  cp -f "${f}" "${REPO_DIR}/rpm/aarch64/"
done
shopt -u nullglob

for arch in x86_64 aarch64; do
  prune_old "${REPO_DIR}/rpm/${arch}" "shva-*.${arch}.rpm" "${KEEP}"
  if command -v rpmsign >/dev/null 2>&1; then
    shopt -s nullglob
    rpms=("${REPO_DIR}/rpm/${arch}"/shva-*.rpm)
    shopt -u nullglob
    for rpm_pkg in "${rpms[@]}"; do
      if ! rpm -K "${rpm_pkg}" 2>/dev/null | grep -q 'signatures OK'; then
        rpm_gpg_bin="$(command -v gpg)"
        rpm_gpg_args=(--batch --yes --no-armor --pinentry-mode loopback)
        [ -n "${PASSPHRASE}" ] && rpm_gpg_args+=(--passphrase "${PASSPHRASE}")
        rpmsign \
          --define "%__gpg ${rpm_gpg_bin}" \
          --define "%_gpg_name ${GPG_KEY}" \
          --define "%__gpg_sign_cmd %{__gpg} ${rpm_gpg_args[*]} -u \"%{?_gpg_name}\" -sbo %{__signature_filename} %{__plaintext_filename}" \
          --addsign "${rpm_pkg}"
      fi
    done
  fi
  createrepo_c --update "${REPO_DIR}/rpm/${arch}"
  "${GPG_COMMON[@]}" "${GPG_SIGN_KEY[@]}" --armor --detach-sign \
    -o "${REPO_DIR}/rpm/${arch}/repodata/repomd.xml.asc" \
    "${REPO_DIR}/rpm/${arch}/repodata/repomd.xml"
done

# ---------------------------------------------------------------------------
# Arch Linux (.pkg.tar.zst)
# ---------------------------------------------------------------------------
echo "==> Updating Arch Linux package pool..."
shopt -s nullglob
for f in "${DIST_DIR}"/shva-*-x86_64.pkg.tar.zst; do
  cp -f "${f}" "${REPO_DIR}/arch/x86_64/"
done
for f in "${DIST_DIR}"/shva-*-aarch64.pkg.tar.zst; do
  cp -f "${f}" "${REPO_DIR}/arch/aarch64/"
done
shopt -u nullglob

for arch in x86_64 aarch64; do
  arch_dir="${REPO_DIR}/arch/${arch}"
  prune_old "${arch_dir}" "shva-*-${arch}.pkg.tar.zst" "${KEEP}"
  shopt -s nullglob
  pkgs=("${arch_dir}"/shva-*.pkg.tar.zst)
  shopt -u nullglob
  for pkg in "${pkgs[@]}"; do
    if [ ! -f "${pkg}.sig" ]; then
      "${GPG_COMMON[@]}" "${GPG_SIGN_KEY[@]}" --detach-sign \
        -o "${pkg}.sig" "${pkg}"
    fi
  done
done

if [ "${SKIP_ARCH_DB}" -eq 0 ] && command -v repo-add >/dev/null 2>&1; then
  echo "==> Rebuilding Arch pacman databases with repo-add..."
  for arch in x86_64 aarch64; do
    arch_dir="${REPO_DIR}/arch/${arch}"
    shopt -s nullglob
    pkgs=("${arch_dir}"/*.pkg.tar.zst)
    shopt -u nullglob
    [ "${#pkgs[@]}" -eq 0 ] && continue
    rm -f "${arch_dir}"/edva.db* "${arch_dir}"/edva.files*
    repo-add --verify "${arch_dir}/edva.db.tar.gz" "${pkgs[@]}"
    "${GPG_COMMON[@]}" "${GPG_SIGN_KEY[@]}" --detach-sign \
      -o "${arch_dir}/edva.db.tar.gz.sig" "${arch_dir}/edva.db.tar.gz"
    "${GPG_COMMON[@]}" "${GPG_SIGN_KEY[@]}" --detach-sign \
      -o "${arch_dir}/edva.files.tar.gz.sig" "${arch_dir}/edva.files.tar.gz"
    # GitHub Pages does not reliably preserve symlinks; replace with real copies.
    for pair in "edva.db:edva.db.tar.gz" "edva.db.sig:edva.db.tar.gz.sig" \
                "edva.files:edva.files.tar.gz" "edva.files.sig:edva.files.tar.gz.sig"; do
      link="${pair%%:*}"
      target="${pair##*:}"
      rm -f "${arch_dir}/${link}"
      cp -f "${arch_dir}/${target}" "${arch_dir}/${link}"
    done
  done
else
  echo "==> Skipping repo-add (either --skip-arch-db set or repo-add not installed)."
fi

echo "==> Repository build complete: ${REPO_DIR}"
