#!/usr/bin/env bash
# scalacheck.sh — Scala ingest gate (.scala, vendored tree-sitter-scala).
#
# Fixture test/scalafix/ — three files, Scala 2 brace syntax and Scala 3 indentation syntax:
#   Geometry.scala — trait Shape, class Circle with a companion object, a case class, an abstract class.
#   Util.scala     — object Helper (square, cube), object Labels (a generic method), object Decoy.
#   Modern.scala   — enum, top-level defs, an extension, a given instance, a class closed by `end`.
#
# WHAT IS INDEXED (queries/scala/tags.scm):
#   class / object / package object / case class -> cls, trait -> iface, enum and `type X = …` -> struct (the
#   row kind @definition.type prints), every `def` (top-level, member, local, extension, inside a given; abstract
#   ones are declarations). A class and its companion object are TWO cls defs of one name: the map merges them
#   into one row with overloads="2", and a construction (`new C(..)`, `C(..)`) is split over both.
#   Calls: f(..), recv.f(..), f[T](..), recv.f[T](..), `new C(..)`, alphanumeric infix `a f b`.
#   `Obj.f(..)`, `this.f(..)` and `super.f(..)` reach the members of the class the receiver names
#   (LangFacts::receiverNarrows), so a same-named method on another object is not a callee.
#   `import a.b.C` and its selectors are import use-sites; `extends B with C` is one base edge PER base.
#
# BLIND SPOTS, each pinned by an arm below so it cannot go silent:
#   * a paren-less member access (`other.area`) is a field read or a nullary call — the grammar cannot
#     tell which, so it is NOT a call edge (arm "paren-less");
#   * `val` / `var` / `given` names and enum cases are not symbols (arm "not symbols");
#   * a wildcard import (`import a.b._`, `import a.b.*`) names no member and mints no import use-site;
#   * symbolic operators (`a + b`, `x :: xs`) are not call edges;
#   * Scala is not bridged to Java or Kotlin: a Scala call never binds a .java definition (arm "no bridge");
#   * no file-to-file dependency edges: `--deps` leaves Scala unmeasured;
#   * `.sc` is NOT routed to Scala (SuperCollider shares the extension; an Ammonite / Mill / Scala CLI script
#     reads as an unsupported extension, counted by --skipped) and neither is `.sbt` (arm ".sc").
#
# Usage:
#   test/scalacheck.sh
#   RIPWIRE_BIN=asan/ripwire test/scalacheck.sh

set -u
ROOT="$( cd "$( dirname "$0" )/.." && pwd )"
BIN="${1:-${RIPWIRE_BIN:-$ROOT/build/ripwire}}"
[ "${BIN#/}" = "$BIN" ] && BIN="$ROOT/$BIN"
FIX="$ROOT/test/scalafix"
TMP="$( mktemp -d )"; trap 'rm -rf "$TMP"' EXIT
fail=0

ok(){ printf '  PASS  %s\n' "$*" || { fail=1; printf '  FAIL  could not write the PASS line for: %s\n' "$*"; }; return 0; }
no(){ printf '  FAIL  %s\n' "$*"; fail=1; }

[ -x "$BIN" ] || { echo "no ripwire binary at $BIN — build first (cmake --build build -j)"; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "python3 required for XML assertions"; exit 2; }
[ -d "$FIX" ] || { echo "no fixture at $FIX"; exit 2; }
mkdir "$TMP/cachehome"; export XDG_CACHE_HOME="$TMP/cachehome"

echo "scalacheck: BIN=$BIN  FIX=$FIX"

MAP_OUT="$TMP/map.xml"
"$BIN" "$FIX" --no-cache >"$MAP_OUT" 2>"$TMP/map.err"
MAP_EXIT=$?
if [ "$MAP_EXIT" -eq 0 ]; then ok "default map: exits 0"; else no "default map: exited $MAP_EXIT: $( cat "$TMP/map.err" )"; fi
if command -v xmllint >/dev/null 2>&1; then
    if xmllint --noout "$MAP_OUT"; then ok "default map: passes xmllint --noout"; else no "default map: xmllint failed"; fi
else
    ok "default map: xmllint absent — skipped"
fi
[ -s "$TMP/map.err" ] && no "default map: unexpected stderr: $( cat "$TMP/map.err" )" || ok "default map: clean stderr"

echo
echo "=== definitions, kinds, scopes, call edges ==="
python3 - "$MAP_OUT" <<'PYEOF' >"$TMP/parsed" 2>&1
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
rows = {}          # file -> list of (kind, name, scope, callees)
for f in root.iter("f"):
    name = f.get("p", "").rsplit("/", 1)[-1]
    rows[name] = [(s.get("t"), s.get("n"), s.get("sc") or "", [c.get("n") for c in s.findall("c")]) for s in f.findall("s")]
    for s in f.findall("s"):
        if name == "Geometry.scala" and s.get("n") == "Circle" and not s.get("sc"):
            print("COMPANION:%s %s" % ("OK" if s.get("overloads") == "2" else "BAD", s.attrib))

def check(label, cond, detail=""):
    print("%s:%s %s" % (label, "OK" if cond else "BAD", detail if not cond else ""))

def syms(file):
    return sorted((t, n, sc) for t, n, sc, _ in rows.get(file, []))

def callees(file, name, scope):
    hit = [c for t, n, sc, c in rows.get(file, []) if n == name and sc == scope]
    return None if len(hit) != 1 else hit[0]

geometry = [
    ("cls", "Base", ""), ("cls", "Circle", ""), ("cls", "Point", ""),   # Circle: class + companion, one merged row (COMPANION)
    ("fn", "apply", "Circle"), ("fn", "area", "Circle"), ("fn", "area", "Shape"), ("fn", "bigger", "Circle"),
    ("fn", "clamp", "Circle"), ("fn", "labelled", "Circle"), ("fn", "pick", "Circle"), ("fn", "sameArea", "Circle"),
    ("fn", "scale", "Circle"), ("fn", "scale", "Shape"),
    ("iface", "Named", ""), ("iface", "Shape", ""), ("struct", "Radius", "Circle"),
]
util = [
    ("cls", "Decoy", ""), ("cls", "Helper", ""), ("cls", "Labels", ""),
    ("fn", "cube", "Helper"), ("fn", "orphan", "Decoy"), ("fn", "render", "Labels"),
    ("fn", "square", "Decoy"), ("fn", "square", "Helper"), ("iface", "Tagged", ""),
]
modern = [
    ("cls", "Ring", ""),
    ("fn", "area", "Ring"), ("fn", "compare", ""), ("fn", "describe", "Color"), ("fn", "diameter", ""), ("fn", "double", ""),
    ("fn", "mix", ""), ("fn", "paint", ""), ("fn", "rank", ""), ("fn", "scale", "Ring"), ("struct", "Color", ""),
]
check("DEFS_GEOMETRY", syms("Geometry.scala") == sorted(geometry), "got %s" % syms("Geometry.scala"))
check("DEFS_UTIL", syms("Util.scala") == sorted(util), "got %s" % syms("Util.scala"))
check("DEFS_MODERN", syms("Modern.scala") == sorted(modern), "got %s" % syms("Modern.scala"))

# not symbols: a val, a given's name, an enum case, a constructor parameter
names = {n for file in rows.values() for _, n, _, _ in file}
check("NOT_SYMBOLS", not ({"Unit", "circleOrdering", "Red", "Green", "r", "seed", "shade"} & names), "leaked %s" % sorted({"Unit", "circleOrdering", "Red", "Green", "r", "seed", "shade"} & names))

def edge(label, file, name, scope, want, absent=()):
    got = callees(file, name, scope)
    cond = got is not None and all(w in got for w in want) and not any(a in got for a in absent)
    check(label, cond, "%s.%s calls %s, want %s without %s" % (scope, name, got, list(want), list(absent)))

edge("CALL_QUALIFIED", "Geometry.scala", "area", "Circle", ["square"])            # Helper.square(r)
got = callees("Geometry.scala", "area", "Circle") or []
check("CALL_QUALIFIED_ONE", got.count("square") == 1, "Circle.area has %d square callees, want 1 (Helper's only)" % got.count("square"))
edge("CALL_NEW_AND_BARE", "Geometry.scala", "scale", "Circle", ["Circle", "clamp"])  # new Circle(clamp(..))
edge("CALL_INFIX", "Geometry.scala", "bigger", "Circle", ["pick"])                 # this pick other
edge("CALL_PARENLESS", "Geometry.scala", "sameArea", "Circle", [], ["area"])       # other.area == area: no edge
edge("CALL_GENERIC", "Geometry.scala", "labelled", "Circle", ["render"])          # Labels.render[Circle](c)
edge("CALL_APPLY_NEW", "Geometry.scala", "apply", "Circle", ["Circle"])
edge("CALL_SAME_OBJECT", "Util.scala", "cube", "Helper", ["square"])
edge("CALL_ENUM_MEMBER", "Modern.scala", "describe", "Color", ["paint"])
edge("CALL_TOPLEVEL", "Modern.scala", "paint", "", ["mix"], ["toString"])
edge("CALL_EXTENSION", "Modern.scala", "diameter", "", ["double"])
edge("CALL_GIVEN_MEMBER", "Modern.scala", "compare", "", ["rank"])
edge("CALL_CREATOR", "Modern.scala", "scale", "Ring", ["Ring"])                   # Ring(inner, outer), no `new`
edge("NO_SELF_CALL", "Util.scala", "orphan", "Decoy", [], ["orphan"])
PYEOF
cat "$TMP/parsed"
for label in DEFS_GEOMETRY DEFS_UTIL DEFS_MODERN COMPANION NOT_SYMBOLS CALL_QUALIFIED CALL_QUALIFIED_ONE CALL_NEW_AND_BARE CALL_INFIX CALL_PARENLESS CALL_GENERIC \
             CALL_APPLY_NEW CALL_SAME_OBJECT CALL_ENUM_MEMBER CALL_TOPLEVEL CALL_EXTENSION CALL_GIVEN_MEMBER CALL_CREATOR NO_SELF_CALL; do
    grep -q "^$label:OK" "$TMP/parsed" && ok "$label" || no "$label: $( grep "^$label:" "$TMP/parsed" || echo 'no verdict line' )"
done

echo
echo "=== the decoy does not win: Helper.square( r ) reaches Helper's square, never Decoy's ==="
"$BIN" "$FIX" --no-cache --callers='Decoy.square' >"$TMP/callers_decoy.xml" 2>&1
"$BIN" "$FIX" --no-cache --callers='Helper.square' >"$TMP/callers_helper.xml" 2>&1
"$BIN" "$FIX" --no-cache --callers='orphan' >"$TMP/callers_orphan.xml" 2>&1
grep -q '<s t="fn" n="Circle.area"' "$TMP/callers_helper.xml" && grep -q '<s t="fn" n="Helper.cube"' "$TMP/callers_helper.xml" \
    && ok "decoy: Helper.square is called by Circle.area and Helper.cube" \
    || no "decoy: Helper.square's callers: $( tail -c 500 "$TMP/callers_helper.xml" )"
if grep -q '<callers [^>]*of="Decoy.square" defs="1" count="0"' "$TMP/callers_decoy.xml"; then
    ok "decoy: Decoy.square is indexed and has no caller"
else
    no "decoy: Decoy.square took a caller, or is not indexed: $( tail -c 500 "$TMP/callers_decoy.xml" )"
fi
grep -q '<callers [^>]*of="orphan" defs="1" count="0"' "$TMP/callers_orphan.xml" && grep -q '<def [^>]*sc="Decoy"' "$TMP/callers_orphan.xml" \
    && ok "decoy: orphan is indexed and has no caller" \
    || no "decoy: orphan: $( head -c 600 "$TMP/callers_orphan.xml" )"

echo
echo "=== bases: extends / with are inheritance edges ==="
"$BIN" "$FIX" --no-cache --lego=Shape >"$TMP/lego.xml" 2>&1
for impl in Circle Ring; do
    grep -q "n=\"$impl\"" "$TMP/lego.xml" && ok "bases: $impl implements Shape (--lego=Shape)" || no "bases: --lego=Shape does not list $impl: $( head -c 800 "$TMP/lego.xml" )"
done
grep -q 'implementors_unread_for_lang' "$TMP/lego.xml" && no "bases: --lego says the implementor relation is unread for Scala" || ok "bases: the implementor relation reads as measured"
# every base of one clause, not the first only: Circle `extends Base[Double](r) with Shape with com.example.util.Tagged`
for base in Base Shape Tagged; do
    "$BIN" "$FIX" --no-cache --uses="$base" >"$TMP/uses_base.xml" 2>&1
    grep -q 'Geometry.scala:1[0-9]' "$TMP/uses_base.xml" \
        && ok "bases: Circle's extends clause is a use of $base" \
        || no "bases: --uses=$base does not name Circle's extends clause: $( tail -c 500 "$TMP/uses_base.xml" )"
done
"$BIN" "$FIX" --no-cache --uses=Named >"$TMP/uses_named.xml" 2>&1
grep -q 'Geometry.scala' "$TMP/uses_named.xml" && grep -q 'Modern.scala' "$TMP/uses_named.xml" \
    && ok "bases: Named is used from Geometry.scala (trait Shape) and Modern.scala (enum Color)" \
    || no "bases: --uses=Named: $( head -c 800 "$TMP/uses_named.xml" )"

echo
echo "=== imports are import use-sites, never calls ==="
"$BIN" "$FIX" --no-cache --uses=Helper >"$TMP/uses_helper.xml" 2>&1
grep -q 'import' "$TMP/uses_helper.xml" && grep -q 'Geometry.scala' "$TMP/uses_helper.xml" && grep -q 'Modern.scala' "$TMP/uses_helper.xml" \
    && ok "imports: Helper is imported by Geometry.scala (plain) and Modern.scala (renamed with as)" \
    || no "imports: --uses=Helper: $( head -c 800 "$TMP/uses_helper.xml" )"
"$BIN" "$FIX" --no-cache --callers=Helper >"$TMP/callers_helperobj.xml" 2>&1
grep -q 'file-scope\|module' "$TMP/callers_helperobj.xml" && no "imports: an import line reads as a caller of Helper: $( head -c 600 "$TMP/callers_helperobj.xml" )" \
    || ok "imports: no import line is a caller of Helper"

echo
echo "=== no bridge: a Scala call does not bind a Java definition of the same name ==="
BR="$TMP/bridge"; mkdir -p "$BR"
printf 'object Caller {\n  def run(): Int = onlyJava(1)\n}\n' >"$BR/Caller.scala"
printf 'public class Lib {\n    static int onlyJava(int x) { return x; }\n}\n' >"$BR/Lib.java"
"$BIN" "$BR" --no-cache >"$TMP/bridge.xml" 2>/dev/null
grep -q 'n="run"' "$TMP/bridge.xml" && grep -q 'n="onlyJava"' "$TMP/bridge.xml" \
    && ok "no bridge: premise — both run (Scala) and onlyJava (Java) are indexed" \
    || no "no bridge: premise — $( head -c 600 "$TMP/bridge.xml" )"
grep -q '<s t="fn" n="run"[^>]*><c n="onlyJava"' "$TMP/bridge.xml" \
    && no "no bridge: Caller.run gained an edge to the Java onlyJava" \
    || ok "no bridge: Caller.run has no edge to the Java onlyJava"

echo
echo "=== a file the grammar cannot finish is counted, never dropped ==="
BAD="$TMP/bad"; mkdir -p "$BAD"
printf 'object Good {\n  def fine(x: Int): Int = x\n}\n' >"$BAD/Good.scala"
printf 'object Broken {\n  def half(x: Int): Int = {\n    if (x >\n' >"$BAD/Broken.scala"
"$BIN" "$BAD" --no-cache >"$TMP/bad.xml" 2>"$TMP/bad.err"
BAD_EXIT=$?
[ "$BAD_EXIT" -eq 0 ] && grep -q 'n="fine"' "$TMP/bad.xml" && grep -q 'n="Broken"' "$TMP/bad.xml" \
    && ok "degraded: a truncated .scala file does not stop the run; what parsed of it and its sibling are indexed" \
    || no "degraded: exit $BAD_EXIT: $( head -c 400 "$TMP/bad.xml" "$TMP/bad.err" )"
"$BIN" "$BAD" --no-cache --skipped >"$TMP/bad_skipped.xml" 2>/dev/null
grep -q 'degraded_parse="1"' "$TMP/bad_skipped.xml" && grep -q '<h p="Broken.scala" why="degraded-parse"' "$TMP/bad_skipped.xml" \
    && ok "degraded: --skipped counts the file whose parse did not complete and names it (why=degraded-parse)" \
    || no "degraded: --skipped: $( tail -c 500 "$TMP/bad_skipped.xml" )"
grep -q '<lang n="scala" files="2"' "$TMP/bad_skipped.xml" \
    && ok "degraded: --skipped lists scala as an extracted language with both files" \
    || no "degraded: no scala lang row: $( tail -c 500 "$TMP/bad_skipped.xml" )"

echo
echo "=== .sc is NOT routed to Scala (SuperCollider shares the extension): counted as unsupported, never silently dropped ==="
SC="$TMP/sc"; mkdir -p "$SC"
printf 'def greet(name: String): String = decorate(name)\n\ndef decorate(s: String): String = s\n\nprintln(greet("x"))\n' >"$SC/build.sc"
printf 'object Kept {\n  def kept(): Int = 1\n}\n' >"$SC/Kept.scala"
"$BIN" "$SC" --no-cache >"$TMP/sc.xml" 2>/dev/null
grep -q 'n="kept"' "$TMP/sc.xml" && ! grep -q 'n="greet"' "$TMP/sc.xml" \
    && ok ".sc: the .scala sibling is indexed and build.sc is not" \
    || no ".sc: $( tail -c 600 "$TMP/sc.xml" )"
"$BIN" "$SC" --no-cache --skipped >"$TMP/sc_skipped.xml" 2>/dev/null
grep -q 'unsupported_ext="1"' "$TMP/sc_skipped.xml" \
    && ok ".sc: --skipped counts build.sc as an unsupported extension" \
    || no ".sc: --skipped: $( tail -c 500 "$TMP/sc_skipped.xml" )"

echo
echo "=== hostile indentation: refused before the parse, in the document, cold and warm ==="
# The vendored scanner keeps one entry per open indentation region and DROPS its whole layout state once the stack no longer fits
# tree-sitter's serialization buffer (about 505 regions): no crash, no ERROR node, and what follows indexed under a wrong scope. So
# ingest refuses a file holding more than kMaxScalaIndentDepth (256) indentation widths open at once (ingest_scala.h
# scalaIndentTooDeep) and rows it in --skipped. Two refused files on purpose (one width over, far over), beside a file exactly at
# the ceiling and a sibling, which are indexed.
NEST="$TMP/nest"; mkdir -p "$NEST"
python3 - "$NEST" <<'PYEOF'
import sys
d = sys.argv[1]
def deep(name, widths):   # `widths` distinct leading-blank widths open at once: 0 (the object), 1 (the def), then one per `if`
    s = "object %s:\n def f(x: Int): Unit =\n" % name
    for w in range(2, widths - 1):
        s += " " * w + "if x > %d then\n" % w
    s += " " * (widths - 1) + "leaf(x)\n"
    return s + "\ndef after%s(): Int = 1\n" % name
open(d + "/Ceiling.scala", "w").write(deep("Ceiling", 256))
open(d + "/Over.scala", "w").write(deep("Over", 257))
open(d + "/Far.scala", "w").write(deep("Far", 700))
open(d + "/Sibling.scala", "w").write("object Sibling {\n  def sibling(): Int = 1\n}\n")
PYEOF
"$BIN" "$NEST" --no-cache >"$TMP/nest.xml" 2>"$TMP/nest.err"
NEST_EXIT=$?
[ "$NEST_EXIT" -eq 0 ] && grep -q 'n="sibling"' "$TMP/nest.xml" && grep -q 'n="Ceiling"' "$TMP/nest.xml" && grep -q 'n="afterCeiling"' "$TMP/nest.xml" \
    && ok "nest: the run exits 0; the sibling and the file AT the ceiling (256 widths) are indexed" \
    || no "nest: exit $NEST_EXIT: $( tail -c 400 "$TMP/nest.xml" ) $( head -c 300 "$TMP/nest.err" )"
grep -q 'n="Over"\|n="Far"\|n="afterOver"\|n="afterFar"' "$TMP/nest.xml" \
    && no "nest: a refused file contributed a symbol: $( grep -o '<s [^>]*n="\(Over\|Far\|afterOver\|afterFar\)"[^>]*>' "$TMP/nest.xml" | head -3 )" \
    || ok "nest: neither refused file contributes a symbol"
nestRows(){ grep -o '<f p="[^"]*" why="nest-refused"[^/]*/>' "$1" | LC_ALL=C sort | tr '\n' ' '; }
"$BIN" "$NEST" --no-cache --skipped >"$TMP/nest_sk.xml" 2>/dev/null
overBytes="$( wc -c <"$NEST/Over.scala" | tr -d ' ' )"; farBytes="$( wc -c <"$NEST/Far.scala" | tr -d ' ' )"
wantRows="<f p=\"Far.scala\" why=\"nest-refused\" bytes=\"$farBytes\" ext=\".scala\"/> <f p=\"Over.scala\" why=\"nest-refused\" bytes=\"$overBytes\" ext=\".scala\"/> "
grep -o '<skipped [^>]*>' "$TMP/nest_sk.xml" | grep -q ' nest_refused="2"' && [ "$( nestRows "$TMP/nest_sk.xml" )" = "$wantRows" ] \
    && ok "nest: --skipped counts nest_refused=\"2\" and itemizes exactly Over.scala (one width over) and Far.scala (700 widths)" \
    || no "nest: --skipped: $( grep -o ' nest_refused="[^"]*"' "$TMP/nest_sk.xml" ) rows: $( nestRows "$TMP/nest_sk.xml" )"
grep -q '<!-- nest_refused= counts' "$TMP/nest_sk.xml" && grep -q 'a .scala file holding more than 256 indentation levels open at once' "$TMP/nest_sk.xml" \
    && ok "nest: the document that carries the rows defines nest_refused= and names the Scala ceiling" \
    || no "nest: nest-refused rows with no legend clause naming the Scala guard"
"$BIN" "$FIX" --no-cache --skipped 2>/dev/null | grep -q 'nest_refused\|nest-refused' \
    && no "nest: --skipped on the clean fixture mentions nest_refused" || ok "nest: --skipped on the clean fixture carries no nest_refused attribute, row or clause"
# warm twin: a refused file must not be cached as "parsed, nothing there"
"$BIN" "$NEST" --cache="$TMP/nest.bin" >"$TMP/nest_cold.xml" 2>/dev/null
"$BIN" "$NEST" --cache="$TMP/nest.bin" >"$TMP/nest_warm.xml" 2>/dev/null
"$BIN" "$NEST" --cache="$TMP/nest.bin" --skipped >"$TMP/nest_warm_sk.xml" 2>/dev/null
cmp -s "$TMP/nest_cold.xml" "$TMP/nest_warm.xml" && grep -q 'n="sibling"' "$TMP/nest_warm.xml" \
    && ok "nest: warm map == cold map" || no "nest: the warm map differs from the cold one"
grep -o '<skipped [^>]*>' "$TMP/nest_warm_sk.xml" | grep -q ' nest_refused="2"' && [ "$( nestRows "$TMP/nest_warm_sk.xml" )" = "$wantRows" ] \
    && ok "nest: a WARM --skipped still counts and itemizes both refusals" \
    || no "nest: warm --skipped lost a refusal: $( grep -o ' nest_refused="[^"]*"' "$TMP/nest_warm_sk.xml" ) rows: $( nestRows "$TMP/nest_warm_sk.xml" )"
# the structural-query walk applies the same refusal instead of parsing what ingest declined
"$BIN" "$NEST" --no-cache --match='(function_definition name: (identifier) @n)' >"$TMP/nest_match.xml" 2>/dev/null
grep -q 'Sibling.scala' "$TMP/nest_match.xml" && ! grep -q 'p="Over.scala\|p="Far.scala' "$TMP/nest_match.xml" && grep -q 'nest_refused="2"' "$TMP/nest_match.xml" \
    && ok "nest: --match hits the sibling, returns nothing inside a refused file, and says nest_refused=\"2\"" \
    || no "nest: --match: $( grep -o '<match[^>]*>' "$TMP/nest_match.xml" | head -c 400 ) $( grep -c 'Over.scala\|Far.scala' "$TMP/nest_match.xml" ) refused-file hit(s)"

echo
echo "=== hostile blank runs: the scanner's int16_t counters saturate (third_party/patches/scala/001) ==="
# 40,000 leading blanks and 40,000 blank lines pass every int16_t counter of the vendored scanner. Upstream's `x++` truncates
# there: a hard abort under the G1 sanitizer stack with clang's -fsanitize=integer, a wrapped count in a plain build. On a plain
# build this arm proves only that the file and the symbols around the runs survive; the clang ASan flavour is the tripwire
# (test/vendorpatchcheck.sh arm N holds the static half).
RUNS="$TMP/runs"; mkdir -p "$RUNS"
python3 - "$RUNS/Runs.scala" <<'PYEOF'
import sys
open(sys.argv[1], "w").write("object Runs {\n  def before(x: Int): Int =\n" + " " * 40000 + "x + 1\n" + "\n" * 40000 + "  def afterRuns(): Int = before(1)\n}\n")
PYEOF
"$BIN" "$RUNS" --no-cache >"$TMP/runs.xml" 2>"$TMP/runs.err"
RUNS_EXIT=$?
[ "$RUNS_EXIT" -eq 0 ] && grep -q '<s t="fn" n="afterRuns"[^>]*><c n="before"' "$TMP/runs.xml" \
    && ok "blank runs: exits 0, and afterRuns (written after both runs) is indexed with its edge to before" \
    || no "blank runs: exit $RUNS_EXIT (134 = an abort): $( tail -c 300 "$TMP/runs.xml" ) $( head -c 300 "$TMP/runs.err" )"

echo
echo "=== THE INVARIANT ARMS: Scala definitions of the same names move no Java or Kotlin row ==="
# SCOPE, measured and stated (2026-12-17): these arms hold what the collapse and the bridge could break. They do NOT show that no
# Java edge ever moves in a mixed repository, and it is not true: the resolver's by-name rules read every language's definitions
# before any language filter, Scala's now among them (the floor arm after this block pins one, beside its Python twin). On
# apache/pekko (603 .java, 2,895 .scala) indexing the Scala files moved the caller or callee count of 231 of 10,824 Java symbols:
# 173 of 417,936 Java out-edges lost, 315 gained, every sampled one a by-name edge between two Java symbols.
# Scala is outside the JVM bridge (LangFacts::edgeFamily), and two things could still move a Java or Kotlin edge when a .scala
# file appears: the decl/def collapse, which runs by NAME before any language filter (graph.h collapseFamilyOf — Scala is a family
# of its own so a Scala body evicts no Java or Kotlin declaration), and any receiver table keyed by class name across languages
# (Scala's class-name receiver rule, resolve.h rule2cMemberRoot, is asked for a Scala reference only). Three trees — Java only,
# Kotlin only, Java and Kotlin with a Java -> Kotlin bridge edge — each against the same tree plus an s/ directory of Scala
# definitions spelling the SAME names, in a split layout. Every non-Scala map row (edges, prov=, amb=), the --callers rows of the
# named definitions and the interface's --lego implementors must be identical.
invTree(){   # $1 = dir, $2 = java|kotlin|both
    mkdir -p "$1/a" "$1/b" "$1/c" "$1/d" "$1/e"
    if [ "$2" != kotlin ]; then
        printf 'package a;\n\npublic class Response {\n    public String body() { return "b"; }\n    public int code() { return 1; }\n}\n' >"$1/a/Response.java"
        printf 'package b;\n\nclass Caller {\n    String go(a.Response r) {\n        r.code();\n        return r.body();\n    }\n    int twice() { return dup() + dup(); }\n    int far() { return Helper.square(2); }\n}\n' >"$1/b/Caller.java"
        printf 'package c;\n\ninterface Svc {\n    String pong();\n}\n\ninterface Marker {\n    void mark();\n}\n\nclass SvcUser implements Marker {\n    String use(Svc s) { return s.pong(); }\n    public void mark() { }\n}\n' >"$1/c/Svc.java"
        printf 'package d;\n\nclass Base {\n    void run() { }\n    static int dup() { return 1; }\n}\n\nclass Derived extends Base {\n    void go() { run(); }\n}\n\nclass Helper extends Base {\n}\n' >"$1/d/Base.java"
        printf 'package e;\n\nclass Dup {\n    static int dup() { return 2; }\n}\n' >"$1/e/Dup.java"
    fi
    if [ "$2" = kotlin ]; then
        printf 'package a\n\nclass Response {\n    fun body(): String = "b"\n    fun code(): Int = 1\n}\n' >"$1/a/Response.kt"
        printf 'package b\n\nclass Caller {\n    fun go(r: a.Response): String {\n        r.code()\n        return r.body()\n    }\n    fun twice(): Int = dup() + dup()\n}\n' >"$1/b/Caller.kt"
        printf 'package c\n\ninterface Svc {\n    fun pong(): String\n}\n\ninterface Marker {\n    fun mark()\n}\n\nclass SvcUser : Marker {\n    fun use(s: Svc): String = s.pong()\n    override fun mark() { }\n}\n' >"$1/c/Svc.kt"
        printf 'package d\n\nopen class Base {\n    open fun run() { }\n}\n\nfun dup(): Int = 1\n\nclass Derived : Base() {\n    fun go() { run() }\n}\n' >"$1/d/Base.kt"
        printf 'package e\n\nobject Dup {\n    fun dup(): Int = 2\n}\n' >"$1/e/Dup.kt"
    fi
    if [ "$2" = both ]; then   # a name only Kotlin defines, called from Java: the existing bridge edge
        printf 'package k\n\nfun onlyKotlin(): Int = 7\n' >"$1/e/Only.kt"
        printf 'package b;\n\nclass Bridge {\n    int cross() { return onlyKotlin(); }\n}\n' >"$1/b/Bridge.java"
    fi
}
addScala(){   # the same names, as Scala definitions with bodies, a trait, an object and a hierarchy
    mkdir -p "$1/s"
    cat >"$1/s/Same.scala" <<'SCALA'
package s

class Response {
  def body(): String = "s"
  def code(): Int = 3
}

trait Svc {
  def pong(): String
}

class SPong extends Svc {
  def pong(): String = "sp"
}

class Base {
  def run(): Unit = ()
  def square(x: Int): Int = x * x
}

object Helper {
  def square(x: Int): Int = x * x
}

object Dup {
  def dup(): Int = 3
}

trait Marker {
  def mark(): Unit
}

class Tagged extends Marker {
  def mark(): Unit = ()
}

object Only {
  def onlyKotlin(): Int = 9
  def use(): Int = onlyKotlin() + Dup.dup()
}
SCALA
}
nonScalaRows(){   # $1 = tree, $2 = the file defining Marker, $3 = --callers selectors. Every non-Scala map row with its amb= and edges, then the callers and implementors
    "$BIN" "$1" --top-k=100000 --no-cache >"$TMP/inv_map.xml" 2>/dev/null
    python3 - "$TMP/inv_map.xml" <<'PYEOF'
import sys, xml.etree.ElementTree as ET
raw = open(sys.argv[1], encoding="utf-8", errors="replace").read()
root = ET.fromstring(raw[raw.find("<r "):])
rows = []
for f in root.iter("f"):
    if f.get("p", "").endswith(".scala"):
        continue
    for s in f.iter("s"):
        key = (f.get("p"), s.get("t"), s.get("n"), s.get("sc") or "")
        rows.append(repr(key + ("amb", s.get("amb") or "", "lpin", s.get("lpin") or "")))
        for c in s.iter("c"):
            rows.append(repr(key + ("c", c.get("n"), c.get("prov") or "")))
print("\n".join(sorted(rows)))
PYEOF
    for target in $3; do   # FILE:name selectors, so both trees ask about the same one definition
        printf 'callers %s: ' "$target"
        "$BIN" "$1" --callers="$target" --no-cache 2>/dev/null | grep -oE '<s t="[a-z]*" n="[^"]*" p="[^"]*"[^>]*>' | LC_ALL=C sort | tr '\n' ' '
        echo
    done
    printf 'lego Marker: '
    "$BIN" "$1" --lego="$2:Marker" --no-cache 2>/dev/null | grep -oE '<impl [^>]*>' | LC_ALL=C sort | tr '\n' ' '
    echo
}
for shape in java kotlin both; do
    INV="$TMP/inv_$shape"; rm -rf "$INV" "$INV.s"; invTree "$INV" "$shape"
    cp -R "$INV" "$INV.s"; addScala "$INV.s"
    markerFile=Svc.java; invTargets="Response.java:body Response.java:code Svc.java:pong Svc.java:mark Base.java:run Base.java:dup Dup.java:dup"
    [ "$shape" = kotlin ] && { markerFile=Svc.kt; invTargets="Response.kt:body Response.kt:code Svc.kt:pong Svc.kt:mark Base.kt:run Base.kt:dup Dup.kt:dup"; }
    [ "$shape" = both ] && invTargets="$invTargets Only.kt:onlyKotlin"
    nonScalaRows "$INV" "$markerFile" "$invTargets" >"$TMP/inv_$shape.base"
    nonScalaRows "$INV.s" "$markerFile" "$invTargets" >"$TMP/inv_$shape.with"
    invEdges="$( grep -c "'c'," "$TMP/inv_$shape.base" )"
    if [ "$invEdges" -lt 3 ] || ! grep -q '^callers Response\.[a-z]*:body: <s ' "$TMP/inv_$shape.base" || ! grep -q '^lego Marker: <impl ' "$TMP/inv_$shape.base"; then
        no "invariant ($shape) presence: the tree without Scala has $invEdges edge row(s) or no caller of body — the comparison would be empty against empty: $( grep '^callers body\|^lego' "$TMP/inv_$shape.base" | head -c 300 )"
    elif cmp -s "$TMP/inv_$shape.base" "$TMP/inv_$shape.with"; then
        ok "invariant ($shape): adding s/Same.scala moved NO non-Scala row — $( grep -c . "$TMP/inv_$shape.base" ) lines (map rows with edges, prov=, amb=; --callers of $( echo $invTargets | wc -w | tr -d ' ' ) definitions; Marker's implementors) identical"
    else
        no "invariant ($shape): adding s/Same.scala moved non-Scala rows: $( diff "$TMP/inv_$shape.base" "$TMP/inv_$shape.with" | head -8 | tr '\n' '|' )"
    fi
    "$BIN" "$INV.s" --no-cache 2>/dev/null | grep -q '<f p="s/Same.scala"' \
        && ok "invariant ($shape): premise — s/Same.scala is indexed in the second tree" || no "invariant ($shape): premise — the Scala file is not in the map"
done
grep -q "'cross', '', 'c', 'onlyKotlin'" "$TMP/inv_both.base" && grep -q "'cross', '', 'c', 'onlyKotlin'" "$TMP/inv_both.with" \
    && ok "invariant (both): premise — the Java -> Kotlin bridge edge (Bridge.cross -> onlyKotlin) exists without Scala, and survived with it" \
    || no "invariant (both): premise — no Java -> Kotlin edge to onlyKotlin in the base tree: $( grep onlyKotlin "$TMP/inv_both.base" | head -3 )"
# Mutation that can fail, and the unbridged state pinned from the Java side: with the Kotlin definition deleted, the Java call has
# no JVM target left. It must NOT bind the Scala onlyKotlin — when the ordered bridge lands, this arm flips and says so.
rm "$TMP/inv_both.s/e/Only.kt"
"$BIN" "$TMP/inv_both.s" --no-cache >"$TMP/inv_mut.xml" 2>/dev/null
grep -q 'n="onlyKotlin"' "$TMP/inv_mut.xml" && ! grep -q 'Only.kt' "$TMP/inv_mut.xml" \
    && ok "invariant mutation: premise — the Kotlin onlyKotlin is gone and the Scala one is still indexed" \
    || no "invariant mutation: premise — the deletion did not take"
grep -q '<s t="fn" n="cross"[^>]*><c n="onlyKotlin"' "$TMP/inv_mut.xml" \
    && no "invariant mutation: Bridge.cross (Java) bound the Scala onlyKotlin — Scala is not in the JVM bridge yet" \
    || ok "invariant mutation: with no Kotlin definition, the Java call binds nothing — it does not reach the Scala namesake (no bridge)"

echo
echo "=== FLOOR: the by-name ladder is language-blind, so a Scala local def can move a Java edge (as a Python one does) ==="
# A cross-directory Java call with ONE Java candidate binds by name. A function-local definition of that name ANYWHERE in the
# tree makes the resolver decline it, whatever language the local def is written in: the rule runs before the language filter.
# That is the base's behaviour for every language pair (the Python twin below is green on a binary without Scala), so it is not
# Scala's to change here, and it is why the invariant above is stated for same-name definitions, not for whole repositories.
# When the resolver learns to ignore an unreachable language's local defs, BOTH twins flip together and this arm is rewritten.
floorTree(){   # $1 = dir
    mkdir -p "$1/a" "$1/b" "$1/c"
    printf 'package a;\nclass User {\n  int run(Builder b) {\n    final Shape<Integer> s = b.add(1);\n    return s.port();\n  }\n}\n' >"$1/a/User.java"
    printf 'package b;\nclass Stage { int port() { return 1; } }\n' >"$1/b/Stage.java"
}
floorCallees(){ "$BIN" "$1" --no-cache --callees=a/User.java:run 2>/dev/null | grep -o '<\(s\|dc\) [^>]*n="port"[^>]*>' | tr '\n' ' '; }
floorTree "$TMP/floor_j"
floorTree "$TMP/floor_s"; printf 'package x\nclass S {\n  def g = {\n    def port: Int = 1\n    port\n  }\n}\n' >"$TMP/floor_s/c/F.scala"
floorTree "$TMP/floor_m"; printf 'package x\nobject T {\n  def port: Int = 1\n}\n' >"$TMP/floor_m/c/F.scala"
floorTree "$TMP/floor_p"; printf 'def g():\n    def port():\n        return 1\n    return port()\n' >"$TMP/floor_p/c/f.py"
FLOOR_J="$( floorCallees "$TMP/floor_j" )"; FLOOR_S="$( floorCallees "$TMP/floor_s" )"; FLOOR_M="$( floorCallees "$TMP/floor_m" )"; FLOOR_P="$( floorCallees "$TMP/floor_p" )"
case "$FLOOR_J" in *'p="b/Stage.java:2"'*) ok "floor: premise — Java only, User.run binds Stage.port by name" ;; *) no "floor: premise — the Java-only tree has no run -> port edge: $FLOOR_J" ;; esac
case "$FLOOR_M" in *'p="b/Stage.java:2"'*) ok "floor: a Scala MEMBER def named port leaves the Java edge alone" ;; *) no "floor: a Scala member def moved the Java edge: $FLOOR_M" ;; esac
case "$FLOOR_P" in *'via="declined"'*) ok "floor: premise — a PYTHON local def named port declines the Java call (the base's own rule, no Scala involved)" ;;
    *) no "floor: the Python twin no longer declines ($FLOOR_P) — the by-name rule changed; re-read this floor and the SCOPE note above" ;; esac
case "$FLOOR_S" in *'via="declined"'*) ok "floor: a SCALA local def named port declines it the same way — disclosed, not hidden (SCOPE note above)" ;;
    *) no "floor: the Scala twin no longer matches the Python one ($FLOOR_S) — if the rule became language-aware, rewrite this arm and the SCOPE note" ;; esac

echo
echo "=== determinism, warm == cold, relative == absolute root ==="
"$BIN" "$FIX" --no-cache >"$TMP/det_a.xml" 2>/dev/null
"$BIN" "$FIX" --no-cache >"$TMP/det_b.xml" 2>/dev/null
grep -qF 'n="labelled"' "$TMP/det_a.xml" && ok "determinism: premise — the first run's map names labelled" || no "determinism: premise — the first run printed no map"
cmp -s "$TMP/det_a.xml" "$TMP/det_b.xml" && ok "determinism: two --no-cache runs byte-identical" || no "determinism: runs differ"
"$BIN" "$FIX" --cache="$TMP/c.bin" >"$TMP/cold" 2>/dev/null
"$BIN" "$FIX" --cache="$TMP/c.bin" >"$TMP/warm" 2>/dev/null
[ -s "$TMP/cold" ] && grep -qF 'n="labelled"' "$TMP/cold" && ok "warm == cold: premise — the cold run's map names labelled" || no "warm == cold: premise — the cold run printed no map"
cmp -s "$TMP/cold" "$TMP/warm" && ok "warm == cold" || no "warm != cold"
# root= is the crawl root as given, and est_tokens= prices the document including it: both are normalised away
NORM='s/ root="[^"]*"//; s/est_tokens="\{0,1\}[0-9]*"\{0,1\}//g'
( cd "$ROOT" && "$BIN" test/scalafix --no-cache 2>/dev/null ) | sed "$NORM" >"$TMP/rel.xml"
sed "$NORM" "$TMP/det_a.xml" >"$TMP/abs.xml"
[ -s "$TMP/rel.xml" ] && cmp -s "$TMP/rel.xml" "$TMP/abs.xml" && ok "a relative and an absolute crawl root give the same map" || no "relative and absolute roots differ"

echo
echo "=== mutation: rename a callee -> its edge vanishes ==="
MUT="$TMP/mut"; mkdir -p "$MUT"
cp "$FIX/Util.scala" "$FIX/Modern.scala" "$MUT/"
sed 's/new Circle(clamp(r \* k))/new Circle(clampX(r * k))/' "$FIX/Geometry.scala" >"$MUT/Geometry.scala"
cmp -s "$FIX/Geometry.scala" "$MUT/Geometry.scala" && no "mutation: premise — the sed changed nothing" || ok "mutation: premise — the call site was rewritten"
"$BIN" "$MUT" --no-cache >"$TMP/mut.xml" 2>/dev/null
python3 - "$TMP/mut.xml" <<'PYEOF' >"$TMP/mut_check"
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
hit = [s for f in root.iter("f") if f.get("p", "").endswith("Geometry.scala") for s in f.findall("s") if s.get("n") == "scale" and s.get("sc") == "Circle"]
edge = len(hit) == 1 and any(c.get("n") == "clamp" for c in hit[0].findall("c"))
print("CALLERS:%d EDGE_GONE:%s" % (len(hit), not edge))
PYEOF
grep -q 'CALLERS:1 EDGE_GONE:True' "$TMP/mut_check" \
    && ok "mutation: Circle.scale is still indexed once and its edge to clamp is gone" \
    || no "mutation: $( cat "$TMP/mut_check" )"

echo
echo "=== --doctor loads the grammar and its query ==="
"$BIN" "$FIX" --doctor >"$TMP/doctor.xml" 2>/dev/null
python3 - "$TMP/doctor.xml" <<'PYEOF' >"$TMP/doctor_check" 2>&1
import sys, xml.etree.ElementTree as ET
rows = [c for c in ET.parse(sys.argv[1]).iter('c') if c.get('n') == 'grammars']
print("GRAMMARS:%s" % ("OK" if len(rows) == 1 and rows[0].get('loaded') == rows[0].get('expected') == '29' else "BAD %s" % [r.attrib for r in rows]))
PYEOF
grep -q '^GRAMMARS:OK' "$TMP/doctor_check" && ok "doctor: all 29 grammars and queries load" || no "doctor: $( cat "$TMP/doctor_check" )"

echo
if [ "$fail" -eq 0 ]; then
    echo "ALL PASS"
    exit 0
else
    echo "SOME CHECKS FAILED"
    exit 1
fi
