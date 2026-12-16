#!/bin/bash
# Link HOL Light's toplevel ocaml-hol with selfie (macOS arm64).
#
# This is run by HOL Light's Makefile, from the HOL Light directory, in place
# of its own 'ocamlfind ocamlmktop' command, when HOLLIGHT_SELFIE is set (see
# hol-light-selfie.patch):
#
#   make HOLLIGHT_SELFIE=/path/to/selfie
#
# Arguments: the OCaml modules to link, as HOL Light's Makefile lists them.
# Output: ./ocaml-hol, a toplevel like the usual one but linked with a custom
# runtime and selfie, and ./selfie.cmi, so that 'Selfie.snap' is known to it.
# The files that are needed to build it are kept in ./selfie-build.
#
# In the toplevel, 'Selfie.snap "file.img";;' writes a checkpoint (it returns
# false, and true when the checkpoint is resumed). Resume it with
# "hol.sh -restore file.img" (see hol-light-selfie.patch).

set -e

if [ $# -lt 1 ]; then
  echo "usage: $0 <module>..." >&2
  exit 1
fi

SELFIE_DIR=$(cd "$(dirname "$0")/.." && pwd)
HOL=$(pwd)
OUT=$HOL/selfie-build
mkdir -p "$OUT"

if [ ! -f "$HOL/hol_loader.cmo" ]; then
  echo "$0 must be run in the HOL Light directory, after hol_loader.cmo is built" >&2
  exit 1
fi
OBJS="$*"

VERSION=$(ocamlc -version)
case "$VERSION" in
  4.14.*|5.*) ;;
  *) echo "OCaml $VERSION is not supported (4.14 or 5 is needed)" >&2; exit 1;;
esac

# selfie library, compiled against this OCaml's headers
for f in Makefile selfie.h selfie.ml selfie_macos.c caml_snap_macos.c; do
  cp "$SELFIE_DIR/$f" "$OUT/$f"
done
make -s -C "$OUT" all

# HOL Light loads camlp5 with topfind at startup. The OCaml packages it
# needs are linked statically too, so that their C stubs are in the
# executable: selfie_dlls.c lists the stub libraries that dlopen() then maps
# to the executable (see selfie_macos.c).
PKGS=zarith
if ocamlfind query camlp5 > /dev/null 2>&1; then
  for p in $(ocamlfind query -r -predicates byte,toploop -format '%p' camlp5); do
    case "$p" in
      compiler-libs*|camlp5|zarith) ;;
      *) PKGS="$PKGS,$p";;
    esac
  done
fi

# C libraries of these packages are linked statically when a .a exists
# (e.g. libgmp.a, libpcre2-8.a): memory they allocate would otherwise come
# from the system malloc and not be saved.
rm -rf "$OUT/static"
mkdir -p "$OUT/static"
DLLS=""
for p in $(echo "$PKGS" | tr , ' '); do
  for a in $(ocamlfind query -predicates byte -format '%d/%a' "$p"); do
    [ -f "$a" ] || continue
    info=$(ocamlobjinfo "$a" 2>/dev/null)
    for l in $(echo "$info" | sed -n 's/^Extra dynamically-loaded libraries://p'); do
      DLLS="$DLLS \"dll${l#-l}.so\","
    done
    ccobjs=$(echo "$info" | sed -n 's/^Extra C object files://p')
    dirs=""
    for w in $ccobjs; do
      if [ "${w#-L}" != "$w" ]; then dirs="$dirs ${w#-L}"; fi
    done
    for w in $ccobjs; do
      case "$w" in
        -l*)
          for d in $dirs /opt/homebrew/lib /usr/local/lib; do
            if [ -f "$d/lib${w#-l}.a" ] && [ ! -e "$OUT/static/lib${w#-l}.a" ]; then
              ln -s "$d/lib${w#-l}.a" "$OUT/static/lib${w#-l}.a"
            fi
          done
          # The stubs of the package itself (e.g. libzarith.a) are found
          # with its directory. A system library must have a static version,
          # otherwise it would be linked dynamically and its memory would not
          # be in the image.
          if [ ! -e "$OUT/static/lib${w#-l}.a" ] \
             && [ ! -f "$(ocamlfind query "$p")/lib${w#-l}.a" ] \
             && [ ! -f "$(ocamlc -where)/lib${w#-l}.a" ]; then
            echo "mkhol.sh: no static library lib${w#-l}.a found (needed by $p)." >&2
            echo "Install it (with Homebrew, the formula that has it) and build again." >&2
            exit 1
          fi;;
      esac
    done
  done
done
echo "const char *const selfie_static_dlls[] = {$DLLS 0};" > "$OUT/selfie_dlls.c"
cc -c -o "$OUT/selfie_dlls.o" "$OUT/selfie_dlls.c"

ocamlfind ocamlmktop -custom -package "$PKGS" -linkpkg \
   -ccopt "-L$OUT/static" -o "$HOL/ocaml-hol" \
   $OBJS -I "$OUT" selfie.cma "$OUT/selfie_dlls.o"
cp "$OUT/selfie.cmi" "$HOL/selfie.cmi"
echo "Linked $HOL/ocaml-hol with selfie (OCaml $VERSION)"
