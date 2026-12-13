#!/usr/bin/env bash
# Execute on a test machine with OpenSSL and PostgreSQL bin tools on PATH.
# The optional argument must be a writable disposable mount, never production storage.
set -Eeuo pipefail
umask 077
unset PGDATABASE PGHOST PGPORT PGUSER PGPASSWORD PGSERVICE PGOPTIONS
script=$(realpath -- "$(dirname -- "$0")/backup-postgres.sh")
dest=${1:-/tmp}
mountpoint -q -- "$dest" || { echo 'Provide a disposable writable mounted directory'; exit 1; }
work=$(mktemp -d)
archive=
old=
cleanup() {
  if [[ -n $archive ]]; then rm -rf -- "$dest/$archive"; fi
  if [[ -n $old ]]; then rm -rf -- "$dest/$old"; fi
  if [[ -f $work/db/postmaster.pid ]]; then pg_ctl -D "$work/db" -m fast -w stop >/dev/null; fi
  rm -rf -- "$work"
}
trap cleanup EXIT
mkdir -m 700 "$work/restore-key" "$work/no-mount"
port=$(python3 - <<'PY'
import socket
with socket.socket() as s:
    s.bind(('127.0.0.1',0))
    print(s.getsockname()[1])
PY
)
LC_ALL=C initdb -D "$work/db" -U postgres -A trust >/dev/null
pg_ctl -D "$work/db" -l "$work/postgres.log" -o "-h 127.0.0.1 -p $port -c unix_socket_directories=" -w start >/dev/null
cert=$work/public.pem
priv=$work/restore-key/private.pem
openssl req -x509 -newkey rsa:3072 -nodes -keyout "$priv" -out "$cert" \
  -days 1 -subj '/CN=Maqwati disposable backup proof' >/dev/null 2>&1
fingerprint=$(openssl x509 -in "$cert" -noout -fingerprint -sha256)
fingerprint=${fingerprint#*=}; fingerprint=${fingerprint//:/}
export PGSERVICEFILE=$work/pg_service.conf
dsn="postgresql://postgres@127.0.0.1:$port"
for part in finance identity gateway; do
  psql "$dsn/postgres" -Xq -v ON_ERROR_STOP=1 -c "CREATE DATABASE backup_${part}"
  psql "$dsn/backup_${part}" -Xq -v ON_ERROR_STOP=1 -c "CREATE TABLE probe(k int PRIMARY KEY, value text); INSERT INTO probe VALUES (1,'synthetic-${part}');"
  printf '[maqwati_backup_%s]\nhost=127.0.0.1\nport=%s\nuser=postgres\ndbname=backup_%s\n' "$part" "$port" "$part" >> "$PGSERVICEFILE"
done
if bash "$script" snapshot "$work/no-mount" "$cert" "$fingerprint"; then exit 1; fi
echo 'PASS absent mount rejected'
archive=$(bash "$script" snapshot "$dest" "$cert" "$fingerprint")
(cd "$dest/$archive" && sha256sum -c SHA256SUMS --quiet)
false_fp=$(printf '%064d' 0)
if bash "$script" snapshot "$dest" "$cert" "$false_fp"; then exit 1; fi
echo 'PASS unpinned recipient rejected'
if openssl cms -decrypt -binary -inform DER -in "$dest/$archive/finance.pgdump.cms" \
   -recip "$cert" >/dev/null 2>&1; then exit 1; fi
echo 'PASS certificate without private key cannot decrypt'
for part in finance identity gateway; do
  openssl cms -decrypt -binary -inform DER -in "$dest/$archive/$part.pgdump.cms" \
    -recip "$cert" -inkey "$priv" > "$work/probe.pgdump"
  psql "$dsn/postgres" -Xq -v ON_ERROR_STOP=1 -c "CREATE DATABASE restore_${part}"
  pg_restore --exit-on-error --single-transaction --no-owner --no-acl -d "$dsn/restore_$part" "$work/probe.pgdump"
  [[ $(psql "$dsn/restore_$part" -XAtq -c 'SELECT value FROM probe WHERE k=1') == "synthetic-$part" ]]
  echo "PASS encrypted $part snapshot restored"
done
python3 - "$dest/$archive/finance.pgdump.cms" "$work/corrupted.cms" <<'PYTEST'
import sys
data=bytearray(open(sys.argv[1],'rb').read())
data[len(data)//2] ^= 1
open(sys.argv[2],'wb').write(data)
PYTEST
if openssl cms -decrypt -binary -inform DER -in "$work/corrupted.cms" \
   -recip "$cert" -inkey "$priv" > /dev/null 2>&1; then exit 1; fi
echo 'PASS altered encrypted backup rejected'
sed '/^\[maqwati_backup_gateway\]/,$d' "$PGSERVICEFILE" > "$work/incomplete.conf"
if archive_bad=$(PGSERVICEFILE="$work/incomplete.conf" bash "$script" snapshot "$dest" "$cert" "$fingerprint"); then
  [[ -z $archive_bad ]] || rm -rf -- "$dest/$archive_bad"
  exit 1
fi
[[ -z $archive_bad && -d "$dest/$archive" ]]
echo 'PASS partial group rejected; prior snapshot retained'
old="maqwati-backup-2000-01-01T000000Z-${archive##*-}"
mv -T "$dest/$archive" "$dest/$old"; archive=
bash "$script" inspect-before "$dest" 2000-01-02 | grep -qx -- "$old"
[[ -d "$dest/$old" ]]
echo 'PASS retention inspection lists but never deletes'
