; ripwire Scala tags — written for ripwire (.scala). tree-sitter/tree-sitter-scala v0.26.15 (ABI 15, vendored at
; third_party/deps/scala), Scala 2 and Scala 3, braces and significant indentation alike. Derived from the grammar's
; node-types.json, not from its upstream queries/tags.scm: upstream tags every val, var, given and class parameter and
; names captures (@definition.object, @reference.interface) this repo's vocabulary does not have.
;
; What the call graph gets:
;   - class / object / package object -> @definition.class (a case class is a class_definition; a companion object is a
;     second class row of the same name, and ingest_scala.h scopes the members of both to that one name);
;     trait -> @definition.interface; enum and a `type X = …` alias with a right-hand side -> @definition.type.
;   - every `def` -> @definition.function: ONE node kind covers top-level, member, local, extension and given-body
;     methods, tagged uniformly like Kotlin's function_declaration. An abstract `def f: T` (function_declaration) is the
;     same capture with no body: a declaration row.
;   - calls: f( .. ), recv.f( .. ), f[ T ]( .. ), recv.f[ T ]( .. ), `new C( .. )`, and the alphanumeric infix form
;     `recv f arg`. `C( .. )` with no `new` (a case-class apply, a Scala 3 creator application) is the bare-call shape
;     and binds the class by name, like Kotlin's constructor calls.
;   - `import a.b.C`, `import a.b.{C, D => E}` and `import a.b.C as D` -> @reference.import on the IMPORTED name
;     (a role="import" use-site, never a call edge).
;   - `extends B( .. ) with C` -> one @reference.base per written base type (LangFacts::basesAsCaptures).
;
; Deliberately NOT captured, each pinned by an arm of test/scalacheck.sh so it cannot go silent:
;   - a PAREN-LESS member access (`xs.size`, `other.area`): a field read or a nullary method call, and the grammar cannot
;     tell which. Capturing it would mint a call edge for every field read; so a nullary call written without `()` is a
;     missing edge — the largest known gap of this query. A paren-less bare name (`area`) is not captured either.
;   - a symbolic operator (`a + b`, `x :: xs`, `p ~> q`): operator_identifier is skipped, so a user-defined `+` gets no
;     caller. Postfix calls (`xs toList`) are skipped too.
;   - val / var / given names, enum cases and class parameters: no definition rows. Scala constants are UpperCamelCase,
;     so there is no case convention to gate on, and capturing every `val` would flood the table with locals and
;     fields (the reasoning queries/kotlin/tags.scm gives for property_declaration). A function VALUE
;     (`val f = (x: Int) => …`) is therefore not a definition.
;   - an abstract type member (`type T`, no right-hand side) and a wildcard import (`import a.b._` / `a.b.*`).
;   - macros and quoted code (`'{ … }`, `${ … }`) are read as written; nothing is expanded.
;
; Metrics: cx / ccx / nest come from the shared walk (if, for, while, each match / catch case arm). `do … while` and
; the `&&` / `||` infix operators are not counted, so those numbers are a floor for Scala.

; ---- definitions ----

(class_definition
  name: (identifier) @name) @definition.class

(object_definition
  name: (identifier) @name) @definition.class

(package_object
  name: (identifier) @name) @definition.class

(trait_definition
  name: (identifier) @name) @definition.interface

(enum_definition
  name: (identifier) @name) @definition.type

; `type Radius = Double`, `opaque type Id = Long`. The `type:` field is the right-hand side: an abstract member has none.
(type_definition
  name: (type_identifier) @name
  type: (_)) @definition.type

(function_definition
  name: (identifier) @name) @definition.function

(function_declaration
  name: (identifier) @name) @definition.function

; ---- references: calls ----

; f( .. )
(call_expression
  function: (identifier) @name) @reference.call

; recv.f( .. )
(call_expression
  function: (field_expression
    field: (identifier) @name)) @reference.call

; f[ T ]( .. )
(call_expression
  function: (generic_function
    function: (identifier) @name)) @reference.call

; recv.f[ T ]( .. )
(call_expression
  function: (generic_function
    function: (field_expression
      field: (identifier) @name))) @reference.call

; new C( .. ), new C[ T ]( .. ), new a.b.C( .. ) — the constructed class, final segment.
(instance_expression
  (type_identifier) @name) @reference.call

(instance_expression
  (generic_type
    type: (type_identifier) @name)) @reference.call

(instance_expression
  (stable_type_identifier
    (type_identifier) @name)) @reference.call

(instance_expression
  (generic_type
    type: (stable_type_identifier
      (type_identifier) @name))) @reference.call

; recv f arg — an alphanumeric infix call. A symbolic operator is an operator_identifier and does not match.
(infix_expression
  operator: (identifier) @name) @reference.call

; ---- references: imports ----

; import a.b.C — the last path segment, only when nothing follows it (no selector list, no wildcard, no rename).
; Unfielded for the same reason as the bases below: `path:` repeats, and the fielded form never reaches the last segment.
(import_declaration
  (identifier) @name .) @reference.import

; import a.b.{C, D => E, F as G} — each selected name; a rename is captured by the name it IMPORTS.
(import_declaration
  (namespace_selectors
    (identifier) @name)) @reference.import

(import_declaration
  (namespace_selectors
    (arrow_renamed_identifier
      name: (identifier) @name))) @reference.import

(import_declaration
  (namespace_selectors
    (as_renamed_identifier
      name: (identifier) @name))) @reference.import

; import a.b.C as D (Scala 3, no braces)
(import_declaration
  (as_renamed_identifier
    name: (identifier) @name)) @reference.import

; ---- references: bases ----
; `extends Base[ T ]( args ) with Mixin with a.b.Other` (Scala 3: `extends A, B`): every written base is a child of the one
; extends_clause, captured by its final segment. The children are matched WITHOUT the `type:` field name on purpose: the
; field repeats, and a fielded pattern yields the first base only (measured on the pinned grammar; scalacheck's base arm
; is the regression). The clause's parent is the class / object / trait / enum node the base edge is drawn from; each
; pattern names that owner, so an enum CASE's own `extends` (`case Red extends Color( 1 )`, no symbol of its own) and an
; anonymous `new A with B { … }` mint no edge.

(class_definition
  extend: (extends_clause
    [ (type_identifier) @name
      (stable_type_identifier (type_identifier) @name)
      (generic_type type: (type_identifier) @name)
      (generic_type type: (stable_type_identifier (type_identifier) @name)) ]) @reference.base)

(object_definition
  extend: (extends_clause
    [ (type_identifier) @name
      (stable_type_identifier (type_identifier) @name)
      (generic_type type: (type_identifier) @name)
      (generic_type type: (stable_type_identifier (type_identifier) @name)) ]) @reference.base)

(trait_definition
  extend: (extends_clause
    [ (type_identifier) @name
      (stable_type_identifier (type_identifier) @name)
      (generic_type type: (type_identifier) @name)
      (generic_type type: (stable_type_identifier (type_identifier) @name)) ]) @reference.base)

(enum_definition
  extend: (extends_clause
    [ (type_identifier) @name
      (stable_type_identifier (type_identifier) @name)
      (generic_type type: (type_identifier) @name)
      (generic_type type: (stable_type_identifier (type_identifier) @name)) ]) @reference.base)

(package_object
  extend: (extends_clause
    [ (type_identifier) @name
      (stable_type_identifier (type_identifier) @name)
      (generic_type type: (type_identifier) @name)
      (generic_type type: (stable_type_identifier (type_identifier) @name)) ]) @reference.base)
