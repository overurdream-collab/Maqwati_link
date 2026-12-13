#!/usr/bin/env bash
# Linux backup runner: file names are fixed labels, never customer identifiers.
set -Eeuo pipefail
umask 077
export TZ=UTC LC_ALL=C

die() { printf '%s\n' "$*" >&2; exit 1; }
usage() { die 'Usage: backup-postgres.sh snapshot MOUNT CERT_PEM SHA256_FINGERPRINT | inspect-before MOUNT YYYY-MM-DD'; }
[[ $# == 3 || $# == 4 ]] || usage
mode=$1
root=$2
[[ -d $root && ! -L $root ]] || die 'Destination must be a pre-provisioned directory'
root=$(realpath -- "$root")
mountpoint -q -- "$root" || die 'Destination mount is unavailable; refusing local fallback'

if [[ $mode == inspect-before ]]; then
  [[ $# == 3 ]] || usage
  [[ $3 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || usage
  [[ $(date -u -d "$3" +%F 2>/dev/null) == "$3" ]] || usage
  count=0
  for d in "$root"/maqwati-backup-*; do
    [[ -d $d && ! -L $d && -f $d/SHA256SUMS ]] || continue
    n=$(basename -- "$d")
    [[ $n =~ ^maqwati-backup-([0-9]{4}-[0-9]{2}-[0-9]{2})T[0-9]{6}Z-[a-zA-Z0-9]+$ ]] || continue
    if [[ ${BASH_REMATCH[1]} < $3 ]]; then printf '%s\n' "$n"; count=$((count+1)); fi
  done
  printf '%s candidate(s); no files deleted.\n' "$count" >&2
  exit 0
fi

[[ $mode == snapshot && $# == 4 ]] || usage
cert=$3
fingerprint=${4^^}
[[ $fingerprint =~ ^[0-9A-F]{64}$ ]] || die 'Provide the verified SHA-256 certificate fingerprint'
[[ -f $cert && ! -L $cert ]] || die 'Recipient certificate is unavailable'
export PGCONNECT_TIMEOUT=10
actual=$(openssl x509 -in "$cert" -noout -fingerprint -sha256)
actual=${actual#*=}; actual=${actual//:/}
[[ ${actual^^} == "$fingerprint" ]] || die 'Recipient certificate fingerprint mismatch'
openssl x509 -in "$cert" -checkend 0 -noout >/dev/null || die 'Recipient certificate is expired'

# The backup process needs only libpq service credentials and the pinned public certificate.
# Its host must not hold the private decryption key.
stage=$(mktemp -d -- "$root/.maqwati-staging.XXXXXXXX")
cleanup() { [[ -z $stage ]] || rm -rf -- "$stage"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

stamp=$(date -u +%FT%H%M%SZ)
nonce=${stage##*.}
name="maqwati-backup-$stamp-$nonce"
for component in finance identity gateway; do
  if ! PGSERVICE="maqwati_backup_$component" pg_dump --format=custom --no-owner --no-privileges --no-password |
       openssl cms -encrypt -binary -stream -aes-256-gcm -outform DER \
        -out "$stage/$component.pgdump.cms" -recip "$cert" \
        -keyopt rsa_padding_mode:oaep -keyopt rsa_oaep_md:sha256; then
    die "Snapshot failed for $component; no backup was published"
  fi
done
(
  cd "$stage"
  sha256sum -- finance.pgdump.cms identity.pgdump.cms gateway.pgdump.cms > SHA256SUMS
  sha256sum -c SHA256SUMS --quiet
  printf '%s\n' 'format=maqwati-postgresql-encrypted-v1' 'scope=independent-database-snapshots' > BACKUP_INFO
)
sync -f -- "$stage"
[[ ! -e $root/$name ]] || die 'Destination name collision'
mv -T -- "$stage" "$root/$name"
stage=
sync -f -- "$root"
printf '%s\n' "$name"
