import assert from "node:assert/strict";
import test from "node:test";
import { approvedEntrypointImport, auditSource, location, quote } from "./audit.mjs";

function audit(text, mode = "handler", extension = "ts") {
  return auditSource("fixture." + extension, text, mode);
}

function observed(text, expected, mode, extension) {
  const result = audit(text, mode, extension);
  assert.deepEqual(result.syntaxErrors, []);
  assert.deepEqual(result.violations.map(({ kind, line, column }) => [kind, line, column]), expected);
  return result.imports.map(({ kind, specifier }) => [kind, specifier]);
}

test("discovers every concrete import and re-export form in source order", () => {
  const text = [
    'import "./side.ts";',
    'import primary from "./default.ts";',
    'import { value, type Model } from "./named.ts";',
    'import * as api from "./namespace.ts";',
    'export { value } from "./export.ts";',
    'export * from "./all.ts";',
    'export * as namespace from "./export-ns.ts";',
    'import X = require("./equals.ts");',
    'import type XType = require("./equals-type.ts");',
    'import Alias = api.value;',
    'import type { Shape } from "./types.ts";',
    'export type { Shape } from "./export-types.ts";',
    'export type * from "./all-types.ts";',
    'type Item = import("./import-type.ts").Item;',
    'type Factory = typeof import("./type-query.ts");',
    'const item = import("./dynamic.ts", { with: { type: "json" } });',
    'const lazy = import(`./template.ts`);',
    'const common = require("./common.ts");',
    'export { primary };',
  ].join("\n");
  assert.deepEqual(observed(text, []), [
    ["import", "./side.ts"], ["import", "./default.ts"], ["import", "./named.ts"],
    ["import", "./namespace.ts"], ["export", "./export.ts"], ["export", "./all.ts"],
    ["export", "./export-ns.ts"], ["import-equals", "./equals.ts"],
    ["import-equals", "./equals-type.ts"], ["type-import", "./types.ts"],
    ["type-export", "./export-types.ts"], ["type-export", "./all-types.ts"],
    ["import-type", "./import-type.ts"], ["import-type", "./type-query.ts"],
    ["dynamic-import", "./dynamic.ts"], ["dynamic-import", "./template.ts"], ["require", "./common.ts"],
  ]);
});

test("reports exact locations and retains duplicate occurrences", () => {
  const result = audit('import "./handler.ts";\n  import "./handler.ts";\n  export * from "node:fs";');
  assert.deepEqual(result.syntaxErrors, []);
  assert.deepEqual(result.imports.map(location), ["fixture.ts:1:8", "fixture.ts:2:10", "fixture.ts:3:17"]);
  assert.deepEqual(result.violations.map(location), ["fixture.ts:3:17"]);
});

test("ignores fake imports in comments, strings, template text, regex and member names", () => {
  assert.deepEqual(observed([
    '// import("node:fs")',
    '/* export * from "npm:blocked" */',
    'const text = "import(\\"node:fs\\")";',
    'const template = `import("npm:blocked") ${1 / 2}`;',
    'const re = /import\\("npm:blocked"\\)/;',
    '/[[a-z]\\/[0-9]]/v.test("ok");',
    'const data = { import() {}, export: 42 }; data.import();',
    'const url = import.meta.url;',
    'interface Loader { import(url: string): Promise<unknown> }',
  ].join("\n"), []), []);
});

test("discovers true directives and rejects unapproved type references", () => {
  assert.deepEqual(observed([
    '/// <reference path="./types.d.ts" />',
    '/// <reference types="node" />',
    '/// <reference lib="dom" />',
    'export {};',
  ].join("\n"), [["reference-types", 2, 23]]), [
    ["reference-path", "./types.d.ts"], ["reference-types", "node"],
  ]);
});

test("M-03B distinguishes postfix non-null division and an actual regex", () => {
  const text = 'const x = n! / Number(Boolean(import(name))) / 2;\nif (x) /["\']/.test("q");\nimport "./after.ts";';
  assert.deepEqual(observed(text, [["dynamic-import", 1, 38]]), [
    ["dynamic-import", undefined], ["import", "./after.ts"],
  ]);
});

for (const [name, separator] of [["U+2028", "\u2028"], ["U+2029", "\u2029"]]) {
  test("M-04 honors " + name + " after line comments", () => {
    const text = '// line' + separator + 'import "npm:blocked";\n// line' + separator + 'export * from "node:fs";';
    assert.deepEqual(observed(text, [["import", 2, 8], ["export", 4, 15]]), [
      ["import", "npm:blocked"], ["export", "node:fs"],
    ]);
  });
}

test("M-05 walks object, array, call and tuple spreads plus a following import", () => {
  const text = [
    'const o = { ...import(name) };',
    'const a = [...import(name)];',
    'call(...import(name));',
    'type T = [...import("node:fs").Tuple];',
    'import "./after.ts";',
  ].join("\n");
  assert.deepEqual(observed(text, [
    ["dynamic-import", 1, 23], ["dynamic-import", 2, 22],
    ["dynamic-import", 3, 16], ["import-type", 4, 21],
  ]), [
    ["dynamic-import", undefined], ["dynamic-import", undefined], ["dynamic-import", undefined],
    ["import-type", "node:fs"], ["import", "./after.ts"],
  ]);
});

for (const [name, separator] of [["LF", "\n"], ["CRLF", "\r\n"], ["CR", "\r"], ["LS", "\u2028"],
  ["PS", "\u2029"], ["comment + LF", " // comment\n"], ["semicolon", "; "]]) {
  test("M-06 visits siblings after import-equals with " + name, () => {
    for (const [statement, [kind, specifier]] of [
      ['import "node:fs";', ["import", "node:fs"]],
      ['export * from "npm:blocked";', ["export", "npm:blocked"]],
      ['import(name);', ["dynamic-import", undefined]],
    ]) {
      const result = audit("import X = Foo.bar" + separator + statement);
      assert.deepEqual(result.syntaxErrors, []);
      assert.deepEqual(result.violations.map((v) => v.kind), [kind]);
      assert.deepEqual(result.imports.map((v) => v.specifier), [specifier]);
      assert.equal(result.violations[0].line, separator === "; " ? 1 : 2);
    }
  });
}

test("M-07 distinguishes function and class expressions, declarations and nested regex", () => {
  const text = [
    'function declared() {} /["\']/.test("a");',
    'class Declared {} /["\']/.test("b");',
    'const f = function () {} / Number(import(name)) / 2;',
    'const c = class {} / Number(import(name)) / 2;',
    'const t = `${(() => function () {} / Number(import(name)) / 2)()}`;',
    'import "./after.ts";',
  ].join("\n");
  assert.deepEqual(observed(text, [
    ["dynamic-import", 3, 42], ["dynamic-import", 4, 36], ["dynamic-import", 5, 52],
  ], "handler", "mjs"), [
    ["dynamic-import", undefined], ["dynamic-import", undefined], ["dynamic-import", undefined],
    ["import", "./after.ts"],
  ]);
});

for (const [name, text, imports] of [
  ["contextual from binding", 'import from from "./handler.ts";', [["import", "./handler.ts"]]],
  ["re-export named import", 'export { foo as import } from "./handler.ts";', [["export", "./handler.ts"]]],
  ["method named import", 'const o = { import() { return 1; } };', []],
  ["regex after for await", 'async function f() { for await (const v of xs) /["\']/.test(v); }', []],
  ["non-null division before relational operator", 'const r = (a! / 2) > 1;', []],
  ["block and regex in template substitution", 'const t = `${(() => { {} /["\']/.test("a"); })()}`;', []],
]) {
  test("P0-02L L-01 accepts " + name, () => assert.deepEqual(observed(text, []), imports));
}

test("P0-02J member-name division and nested import types stay audited", () => {
  const text = [
    'obj.default / Number(import("npm:blocked")) / 2;',
    'obj.in / Number(import("node:fs")) / 2;',
    'cfg?.return / Number(import(name)) / 2;',
    'interface Seen { import(x: typeof import("npm:blocked")): void; }',
  ].join("\n");
  assert.deepEqual(observed(text, [
    ["dynamic-import", 1, 29], ["dynamic-import", 2, 24],
    ["dynamic-import", 3, 29], ["import-type", 4, 42],
  ]), [
    ["dynamic-import", "npm:blocked"], ["dynamic-import", "node:fs"],
    ["dynamic-import", undefined], ["import-type", "npm:blocked"],
  ]);
});

test("exact entrypoint allowlist accepts only the two established literals", () => {
  const text = 'import "./handler.ts"; import("' + approvedEntrypointImport + '");';
  assert.deepEqual(observed(text, [], "entrypoint"), [
    ["import", "./handler.ts"], ["dynamic-import", approvedEntrypointImport],
  ]);
  assert.deepEqual(observed('import("' + approvedEntrypointImport + '");', [["dynamic-import", 1, 8]]), [
    ["dynamic-import", approvedEntrypointImport],
  ]);
  // Legacy floating esm.sh URL must now be rejected everywhere
  assert.deepEqual(
    observed('import "https://esm.sh/@supabase/supabase-js@2";', [["import", 1, 8]], "entrypoint"),
    [["import", "https://esm.sh/@supabase/supabase-js@2"]],
  );
});

for (const specifier of [
  "", "../handler.ts", "./../handler.ts", "./nested/../../handler.ts", "./nested/..",
  "./nested/.. /handler.ts", "./%2e%2e/handler.ts", "./%252e%252e/handler.ts",
  "./%2f..%5cfoo.ts", "./nested\\foo.ts", "./file.ts:stream", ".//outside.ts",
  "/etc/example.ts", "C:/dir/file.ts", "file:///tmp/source.ts", "node:fs", "npm:package",
  "@supabase/supabase-js@2", "https://esm.sh/@supabase/supabase-js@2", "https://example.invalid/package@2",
  "https://ESM.sh/@supabase/supabase-js@2", "https://esm.sh/@supabase/supabase-js@2?target=x",
  "https://esm.sh/@supabase/x/../supabase-js@2", "https://esm.sh/@supabase/%2e%2e/supabase-js@2",
  "https://esm.sh/@supabase/supabase-js@2.99.0", "https://esm.sh/@supabase/supabase-js@2.121.0", "https://esm.sh/@supabase/supabase-js@3",
  "npm:@supabase/supabase-js@2.121.0", "./Handler.ts", "./file.ts#hash", "./file.ts?query", "./file\u0000.ts",
]) {
  test("entrypoint rejects " + quote(specifier), () =>
    assert.deepEqual(observed("import " + JSON.stringify(specifier), [["import", 1, 8]], "entrypoint"),
      [["import", specifier]]));
}

for (const specifier of [
  "../file.ts", "./nested/../file.ts", "./%2E%2E/file.ts", "./../file.ts", "./nested/.. /file.ts",
  ".\\file.ts", "./nested\\file.ts", ".//file.ts", "./file.ts:stream", "./file.ts?query",
  "https://unapproved.invalid/module", "npm:demo", "node:os",
]) {
  test("handler rejects " + quote(specifier), () =>
    assert.deepEqual(observed("export * from " + JSON.stringify(specifier), [["export", 1, 15]]),
      [["export", specifier]]));
}

for (const expression of ["name", '"./" + "handler.ts"', "`./${name}.ts`",
  '("./handler.ts")', '"./handler.ts" as string', 'cond ? "./handler.ts" : "./other.ts"']) {
  test("rejects ambiguous dynamic expression " + expression, () =>
    assert.deepEqual(observed("import(" + expression + ")", [["dynamic-import", 1, 8]]),
      [["dynamic-import", undefined]]));
}

test("nested imports and invalid dynamic options are rejected cleanly", () => {
  const text = 'import("./handler.ts", { with: import(name) });';
  const result = audit(text);
  assert.deepEqual(result.syntaxErrors, []);
  assert.deepEqual(
    result.violations.map(({ kind, line, column }) => [kind, line, column]),
    [["dynamic-import-options", 1, 24], ["dynamic-import", 1, 39]],
  );
  for (const badOpts of [
    'const opts = {}; import("./handler.ts", opts);',
    'const v = "json"; import("./handler.ts", { with: { type: v } });',
    'import("./handler.ts", { assert: { type: "json" } });',
    'import("./handler.ts", { ...({ with: { type: "json" } }) });',
  ]) {
    const r = audit(badOpts);
    assert.ok(r.violations.some((v) => v.kind === "dynamic-import-options"), badOpts);
  }
  assert.deepEqual(
    observed('import("./data.json", { with: { type: "json" } });', []),
    [["dynamic-import", "./data.json"]],
  );
  assert.deepEqual(
    observed('import "./data.json";', [["import", 1, 8]]),
    [["import", "./data.json"]],
  );
});

test("uses cooked literal values and escapes lone surrogates in diagnostics", () => {
  const text = String.raw`import "./\u0068andler.ts"; import "./\uD83D\uDE00.ts"; import "./\uD800.ts";`;
  assert.deepEqual(observed(text, [["import", 1, 64]]), [
    ["import", "./handler.ts"], ["import", "./😀.ts"], ["import", "./\uD800.ts"],
  ]);
  assert.match(audit(text).violations[0].message, /\\ud800/);
  assert.deepEqual(observed(String.raw`import "\x6epm:blocked"; export * from "./\u{2e}\u{2e}/x.ts";`, [
    ["import", 1, 8], ["export", 1, 40],
  ]), [["import", "npm:blocked"], ["export", "./../x.ts"]]);
  assert.deepEqual(observed(String.raw`const \u0061 = 1; import "./handler.ts";`, []), [["import", "./handler.ts"]]);
});

for (const text of [
  'import { x from "./handler.ts"', 'const n = `unterminated', 'const n = /unterminated',
  'import "\\u{110000}";', 'const n = ;', 'import(name, {}, {})', 'import(...values)',
  'import()', 'import `./handler.ts`;', String.raw`\u0069mport("node:fs");`,
  String.raw`import value fr\u006fm "./local.ts";`,
]) {
  test("fails closed on malformed source " + quote(text), () => {
    const result = audit(text);
    assert.ok(result.syntaxErrors.length > 0, "expected parser or grammar diagnostic");
    assert.ok(result.syntaxErrors.every((error) => error.line >= 1 && error.column >= 1));
  });
}

test("enforces ambient module declarations, JSDoc @import, multiline imports, nested templates, empty/large files, and extension allowlist", () => {
  assert.deepEqual(
    observed('declare module "npm:blocked" { export const x: number; }\n', [["module-declaration", 1, 16]]),
    [["module-declaration", "npm:blocked"]],
  );
  assert.deepEqual(
    observed('/** @import { X } from "npm:blocked" */\nexport const x = 1;\n', [["jsdoc-import", 1, 24]], "handler", "mjs"),
    [["jsdoc-import", "npm:blocked"]],
  );
  assert.deepEqual(
    observed('import {\n  a,\n  type b,\n} from "./handler.ts";\n', []),
    [["import", "./handler.ts"]],
  );
  assert.deepEqual(
    observed('const s = `${`inner ${(() => import(x))()}`}`;\n', [["dynamic-import", 1, 37]]),
    [["dynamic-import", undefined]],
  );
  assert.deepEqual(observed("", []), []);

  const largePrefix = "// pad\n".repeat(10_000) + 'import "./handler.ts";\n';
  assert.deepEqual(observed(largePrefix, []), [["import", "./handler.ts"]]);
  const largeBad = largePrefix + 'import "node:fs";\n';
  const badRes = audit(largeBad);
  assert.equal(badRes.violations.length, 1);
  assert.equal(badRes.violations[0].line, 10_002);

  for (const badName of ["payload.txt", "README", "script.py"]) {
    const extRes = auditSource(badName, 'import "npm:blocked";', "handler");
    assert.ok(extRes.syntaxErrors.length > 0, `expected unsupported extension failure for ${badName}`);
  }
});

test("L-01 & L-02B hardening enforces Deno comment directives, reference lib/no-default-lib, and local target extensions", () => {
  // Comments with @deno-types, @ts-types, and @jsxImportSource must be audited cleanly
  for (const [label, src, ext, expectedKind] of [
    ["remote deno-types", '// @deno-types="https://evil.example/evil.d.ts"\nimport "./handler.ts";\n', "ts", "deno-types"],
    ["traversal deno-types", '// @deno-types="../other/secret.d.ts"\nimport "./handler.ts";\n', "ts", "deno-types"],
    ["traversal ts-types", '// @ts-types="../other/secret.d.ts"\nimport "./handler.ts";\n', "ts", "ts-types"],
    ["block deno-types", '/* @deno-types="npm:bad-types" */\nexport {};\n', "ts", "deno-types"],
    ["unquoted deno-types", '// @deno-types=node:fs\nexport {};\n', "ts", "deno-types"],
    ["jsxImportSource remote", '/** @jsxImportSource https://evil.example/react */\nexport const C = 1;\n', "tsx", "jsx-import-source"],
    ["jsxImportSource npm", '// @jsxImportSource npm:preact\nexport const C = 1;\n', "tsx", "jsx-import-source"],
    ["reference-lib npm", '/// <reference lib="npm:evil" />\nexport {};\n', "ts", "reference-lib"],
    ["reference-lib url", '/// <reference lib="https://evil.example/lib" />\nexport {};\n', "ts", "reference-lib"],
    ["no-default-lib", '/// <reference no-default-lib="true" />\nexport {};\n', "ts", "no-default-lib"],
    ["non-code local import", 'import "./notes.txt";\n', "ts", "import"],
  ]) {
    const res = audit(src, "handler", ext);
    assert.equal(res.syntaxErrors.length, 0, label);
    assert.ok(res.violations.some((v) => v.kind === expectedKind), `${label}: ${JSON.stringify(res.violations)}`);
  }

  // Allowed local @deno-types and standard libs pass, and string literals mentioning directives are ignored
  assert.equal(
    audit('// @deno-types="./types.d.ts"\n/// <reference lib="deno.ns" />\nimport "./handler.ts";\n').violations.length,
    0,
  );
  assert.equal(
    audit('const doc = "// @deno-types=\\"https://evil.example/a.d.ts\\"";\nconst doc2 = "/* @jsxImportSource npm:evil */";\n// Note: @deno-types prose comment without assignment is allowed\n').violations.length,
    0,
  );
});
