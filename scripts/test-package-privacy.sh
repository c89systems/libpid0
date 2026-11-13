#!/usr/bin/env bash
set -euo pipefail
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
verify="$root/scripts/package-verify.sh"
mkdir -p "$root/build"
work=$(mktemp -d "$root/build/package-privacy.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
fail() { printf 'package privacy: %s\n' "$*" >&2; exit 1; }
for path in "$root" "$HOME" "$work/deps" "$work/toolchains"; do
  mkdir -p "$work/scan"
  printf '\0\377%s\0' "$path" > "$work/scan/payload"
  if CPKT_DEPENDENCY_CACHE="$work/deps" CPKT_TOOLCHAIN_CACHE="$work/toolchains" \
      "$verify" --verify-paths "$work/scan" fixture > "$work/log" 2>&1; then fail 'accepted a private binary path'; fi
  grep -F 'contains local path material' "$work/log" >/dev/null || fail 'incorrect path diagnostic'
done
printf 'public payload\n' > "$work/scan/payload"
"$verify" --verify-paths "$work/scan" fixture

description=$("$root/scripts/cpkt-toolchains.sh" discover x86_64-linux-gnu)
cc=$(sed -n 's/^cc=//p' <<<"$description")
readelf=$(sed -n 's/^readelf=//p' <<<"$description")
[[ -x "$cc" && -x "$readelf" ]] || fail 'prepare pinned native tools before the privacy test'
printf 'int main(void) { return 0; }\n' > "$work/main.c"
mkdir "$work/elf"
for rpath in '/opt/private' '$ORIGIN:/opt/private' '$ORIGIN/lib:/opt/private' '$ORIGIN:' ':$ORIGIN'; do
  "$cc" "$work/main.c" "-Wl,-rpath,$rpath" -o "$work/elf/payload"
  if "$verify" --verify-elf "$work/elf" fixture "$readelf" > "$work/log" 2>&1; then fail "accepted RPATH $rpath"; fi
  grep -F 'non-relocatable ELF runtime path' "$work/log" >/dev/null || fail 'incorrect RPATH diagnostic'
done
mkdir "$work/failing-file"
printf '#!/usr/bin/env bash\nexit 1\n' > "$work/failing-file/file"
chmod +x "$work/failing-file/file"
"$cc" "$work/main.c" '-Wl,-rpath,/opt/private' -o "$work/elf/payload"
if PATH="$work/failing-file:$PATH" "$verify" --verify-elf "$work/elf" fixture "$readelf" > "$work/log" 2>&1; then
  fail 'ELF inspection skipped a non-portable binary when file failed'
fi
grep -F 'non-relocatable ELF runtime path' "$work/log" >/dev/null || fail 'ELF inspection depends on host file classification'
"$cc" "$work/main.c" '-Wl,-rpath,$ORIGIN/lib' -o "$work/elf/payload"
"$verify" --verify-elf "$work/elf" fixture "$readelf"
"$cc" "$work/main.c" -Wl,--dynamic-linker,/opt/private-loader -o "$work/elf/payload"
if "$verify" --verify-elf "$work/elf" fixture "$readelf" > "$work/log" 2>&1; then fail 'accepted private interpreter'; fi
grep -F 'non-portable ELF interpreter' "$work/log" >/dev/null || fail 'incorrect interpreter diagnostic'
printf 'package privacy: private paths, mixed RPATHs and interpreters rejected\n'
