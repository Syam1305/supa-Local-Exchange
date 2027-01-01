import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, dirname, join, resolve } from "node:path";
import { pathToFileURL, fileURLToPath } from "node:url";
import test from "node:test";
import { parseDocument } from "yaml";

const cliUrl = new URL("./cli.mjs", import.meta.url);
const cli = fileURLToPath(cliUrl);
const cliPath = ".github/scripts/edge-import-auditor/cli.mjs";
const workflowPath = new URL("../../workflows/edge_functions_deno_ci.yml", import.meta.url);
const reconcileWorkflowPath = new URL("../../workflows/reconcile_account_deletions.yml", import.meta.url);
const document = parseDocument(readFileSync(workflowPath, "utf8"), { uniqueKeys: true });
assert.deepEqual(document.errors, []);
assert.deepEqual(document.warnings, []);
const workflow = document.toJS();
const reconcileDocument = parseDocument(readFileSync(reconcileWorkflowPath, "utf8"), { uniqueKeys: true });
assert.deepEqual(reconcileDocument.errors, []);
assert.deepEqual(reconcileDocument.warnings, []);
const reconcileWorkflow = reconcileDocument.toJS();
const steps = workflow.jobs["verify-edge-functions"].steps;
const step = (id) => steps.find((entry) => entry.id === id);

const realRepoRoot = fileURLToPath(new URL("../../..", import.meta.url));
const realDenoJson = readFileSync(join(realRepoRoot, "supabase/functions/deno.json"));
const realDenoLock = readFileSync(join(realRepoRoot, "supabase/functions/deno.lock"));

const bash = process.env.EDGE_AUDIT_BASH ??
  (process.platform === "win32" ? "C:/Program Files/Git/bin/bash.exe" : "bash");
const names = ["expire-stale-allocations", "reconcile-account-deletions", "request-account-deletion"];
const functionRoot = "supabase/functions/";
const firstFunction = functionRoot + names[0] + "/";
const nestedPath = firstFunction + "sub folder 日本語/index.ts";
const oddPath = firstFunction + (process.platform === "win32" ? "with space 😀.mts" : "with space\n😀.mts");

function fixture(t) {
  const base = resolve(tmpdir());
  const root = mkdtempSync(join(base, "edge-import-audit-"));
  assert.equal(dirname(root), base);
  t.after(() => rmSync(root, { recursive: true, force: true }));

  function write(file, data) {
    const path = join(root, file);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, data);
    return path;
  }

  for (const name of names) {
    const path = functionRoot + name + "/";
    write(path + "index.ts", 'import "./handler.ts";');
    write(path + "handler.ts", "export {};");
    write(path + "handler_test.ts", 'import "./handler.ts";');
  }
  write(functionRoot + "deno.json", realDenoJson);
  write(functionRoot + "deno.lock", realDenoLock);
  // Load the production CLI with its installed dependencies, using the fixture as cwd.
  write(cliPath, "import {runCli} from " + JSON.stringify(pathToFileURL(cli).href) +
    ";\nprocess.exitCode = runCli(process.argv.slice(2));\n");

  function run(program, args, env = {}) {
    const result = spawnSync(program, args, {
      cwd: root, encoding: "utf8", env: { ...process.env, ...env }, timeout: 30_000,
    });
    if (result.error) throw result.error;
    assert.equal(result.signal, null);
    return result;
  }

  return { root, write, run };
}

function runCli(repo, args) {
  return repo.run(process.execPath, [cli, ...args]);
}

function shell(repo, id, env = {}) {
  const output = join(repo.root, id + ".output");
  const result = repo.run(bash, ["--noprofile", "--norc", "-c", step(id).run], {
    ...env, GITHUB_OUTPUT: output,
  });
  return { ...result, outputs: existsSync(output) ? readFileSync(output, "utf8") : "" };
}

test("workflow YAML keeps permissions, pinned actions, locked dependencies and new AST invocations", () => {
  assert.deepEqual(workflow.permissions, { contents: "read" });
  assert.deepEqual(Object.keys(workflow.on).sort(), ["pull_request", "push", "workflow_dispatch"]);
  for (const action of steps.filter((entry) => entry.uses)) assert.match(action.uses, /@[a-f0-9]{40}$/);
  assert.equal(steps.find((entry) => entry.uses?.startsWith("actions/checkout@")).with["persist-credentials"], false);
  const install = steps.findIndex((entry) => entry.run?.includes("npm ci --ignore-scripts --no-audit --no-fund"));
  const tests = steps.findIndex((entry) => entry.run === "npm test");
  assert.ok(install >= 0 && tests > install && steps.indexOf(step("import_audit")) > tests);
  assert.equal(steps[install]["working-directory"], dirname(cliPath));
  assert.equal(steps[tests]["working-directory"], dirname(cliPath));
  assert.match(step("import_audit").run, /node \.github\/scripts\/edge-import-auditor\/cli\.mjs audit/);
  assert.match(step("cache_deps").run, /deno cache --frozen --config=supabase\/functions\/deno\.json --lock=supabase\/functions\/deno\.lock/);
  const allCommands = steps.map((entry) => entry.run ?? "").join("\n");
  assert.doesNotMatch(allCommands, /audit_edge_imports\.py|supabase-js-ci-contract|import_map\.json|secrets\.|^\s*(?:sudo\s+)?(?:docker|psql|supabase)\b/im);
  assert.match(step("check_handlers").run, /deno check --frozen --no-remote --config=supabase\/functions\/deno\.json/);
  assert.match(step("check_entrypoints").run, /deno check --frozen --no-remote --config=supabase\/functions\/deno\.json/);
  assert.match(step("test_handlers").run, /deno test --no-prompt --frozen --no-remote --config=supabase\/functions\/deno\.json/);
  for (const [id, group] of [["cache_deps", "entrypoints"], ["check_handlers", "handlers"], ["check_entrypoints", "entrypoints"], ["test_handlers", "tests"]]) {
    assert.ok(step(id).run.includes(cliPath + " list " + group));
    assert.match(step(id).run, /mapfile -d ''/);
  }
  assert.deepEqual(reconcileWorkflow.permissions, { contents: "read" });
  const reconcileTriggerRun = reconcileWorkflow.jobs.reconcile.steps[1].run;
  assert.match(reconcileTriggerRun, /trap 'rm -f "\$RESP_FILE"' EXIT/);
});

test("Git Bash/Linux bash -n validates every YAML run block across both workflows", (t) => {
  const repo = fixture(t);
  for (const [index, entry] of steps.entries()) {
    if (!entry.run) continue;
    const file = "workflow-step-" + index + ".sh";
    repo.write(file, entry.run);
    const result = repo.run(bash, ["--noprofile", "--norc", "-n", file]);
    assert.equal(result.status, 0, entry.name + ": " + result.stderr);
  }
  for (const [index, entry] of reconcileWorkflow.jobs.reconcile.steps.entries()) {
    if (!entry.run) continue;
    const file = "reconcile-step-" + index + ".sh";
    repo.write(file, entry.run);
    const result = repo.run(bash, ["--noprofile", "--norc", "-n", file]);
    assert.equal(result.status, 0, entry.name + ": " + result.stderr);
  }
});

test("discovers all functions and code with lossless NUL paths and audits nested index files", (t) => {
  const repo = fixture(t);
  repo.write(nestedPath, 'import "./handler.ts";');
  repo.write(dirname(nestedPath) + "/handler.ts", "export {};");
  repo.write(oddPath, "export {};");
  repo.write(firstFunction + "another.cts", "export {};");
  repo.write(firstFunction + "another.cjs", "module.exports = {};");
  const entrypoints = runCli(repo, ["list", "entrypoints"]);
  assert.equal(entrypoints.status, 0, entrypoints.stderr);
  assert.deepEqual(entrypoints.stdout.split("\0"), [
    firstFunction + "index.ts", nestedPath, ...names.slice(1).map((name) => functionRoot + name + "/index.ts"), "",
  ]);
  const all = runCli(repo, ["list", "sources"]);
  assert.equal(all.status, 0, all.stderr);
  assert.equal(all.stdout.split("\0").length - 1, 14);
  assert.ok(all.stdout.split("\0").includes(oddPath));
  const audited = runCli(repo, ["audit"]);
  assert.equal(audited.status, 0, audited.stderr);
  assert.equal(audited.stdout, "AST import audit passed: 14 files across 3 registered Edge Functions.\n");

  repo.write(nestedPath, 'import "node:fs";');
  const rejected = shell(repo, "import_audit");
  assert.equal(rejected.status, 3);
  assert.ok(rejected.stderr.includes(nestedPath + ':1:8: Unapproved entrypoint specifier "node:fs"'));
  assert.match(rejected.outputs, /exit_code=3/);
});

test("project audit checks exact local file identity and case", (t) => {
  const repo = fixture(t);
  const source = firstFunction + "handler.ts";
  repo.write(firstFunction + "Space ü.ts", "export {};");
  repo.write(source, 'import "./Space ü.ts";');
  assert.equal(runCli(repo, ["audit"]).status, 0);
  for (const spec of ["./space ü.ts", "./absent.ts", "./%2e%2e/handler.ts", "../handler.ts"]) {
    repo.write(source, "import " + JSON.stringify(spec));
    const result = runCli(repo, ["audit"]);
    assert.equal(result.status, 3);
    assert.ok(result.stderr.includes("handler.ts:1:8:"));
  }
});

for (const [name, prepare, expected] of [
  ["unregistered directory", (r) => r.write(functionRoot + "unregistered/index.ts", ""), /Unregistered Edge Function/],
  ["root script", (r) => r.write(functionRoot + "root.mts", ""), /Root-level script/],
  ["missing registered directory", (r) => rmSync(join(r.root, functionRoot + names[1]), { recursive: true }), /Missing registered/],
  ["missing entrypoint", (r) => rmSync(join(r.root, firstFunction + "index.ts")), /Missing required entrypoint/],
  ["missing tests", (r) => rmSync(join(r.root, firstFunction + "handler_test.ts")), /No \*_test\.ts/],
  ["noncanonical extension", (r) => r.write(firstFunction + "upper.TS", ""), /must use lowercase/],
  ["missing deno.json", (r) => rmSync(join(r.root, functionRoot + "deno.json")), /Missing required deno\.json/],
  ["tampered deno.json", (r) => r.write(functionRoot + "deno.json", '{"lock":{"frozen":true},"compilerOptions":{"checkJs":true},"imports":{"@supabase/supabase-js":"npm:evil@1"}}'), /must strictly pin/],
  ["missing deno.lock", (r) => rmSync(join(r.root, functionRoot + "deno.lock")), /Missing required deno\.lock/],
  ["tampered deno.lock remote", (r) => r.write(functionRoot + "deno.lock", '{"version":"4","remote":{"https://evil.example/a.ts":"abc"}}'), /must not contain/],
  ["symlink or junction", (r) => {
    r.write("outside/helper.ts", "export {};");
    symlinkSync(join(r.root, "outside"), join(r.root, firstFunction + "link"), "junction");
  }, /Symlink or junction/],
]) {
  test("layout rejects " + name, (t) => {
    const repo = fixture(t);
    prepare(repo);
    const result = shell(repo, "import_audit");
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, expected);
    assert.match(result.outputs, /exit_code=1/);
  });
}

test("actual workflow Bash propagates parser, UTF-8 and policy errors", (t) => {
  const repo = fixture(t);
  const clean = shell(repo, "import_audit");
  assert.equal(clean.status, 0, clean.stderr);
  assert.match(clean.outputs, /exit_code=0/);
  repo.write(firstFunction + "handler.ts", 'import "./\\uD800.ts";'); // Keep the real JavaScript escape in the fixture.
  const lone = shell(repo, "import_audit");
  assert.equal(lone.status, 3);
  assert.match(lone.stderr, /\\ud800/);
  for (const [body, expected] of [['const broken = ;', /PARSER ERROR .*handler\.ts:1:16: TS/],
    [Buffer.from([0xff, 0xfe, 0xfd]), /AUDIT ERROR .*handler\.ts/]]) {
    repo.write(firstFunction + "handler.ts", body);
    const result = shell(repo, "import_audit");
    assert.equal(result.status, 2, result.stderr);
    assert.match(result.stderr, expected);
    assert.match(result.outputs, /exit_code=2/);
  }
});

test("local Bash simulation sends all Deno files and propagates mocked runtime failures", (t) => {
  const repo = fixture(t);
  repo.write(nestedPath, "export {};");
  repo.write(oddPath, "export {};");
  const mock = repo.write("bin/deno", [
    "#!/usr/bin/env bash",
    "printf '%s\\0' CALL \"$@\" >> \"$EDGE_TEST_DENO_CALLS\"",
    "if [[ $1 == test ]]; then printf 'ok | 33 passed | 0 failed\\n'; fi",
    "exit \"${EDGE_TEST_DENO_EXIT:-0}\"",
  ].join("\n") + "\n");
  // Git Bash recognizes the executable script on Windows.
  const chmod = repo.run(bash, ["-c", "chmod +x bin/deno"]);
  assert.equal(chmod.status, 0, mock);
  const log = join(repo.root, "deno-calls").replaceAll("\\", "/");
  const env = {
    PATH: join(repo.root, "bin") + delimiter + process.env.PATH,
    EDGE_TEST_DENO_CALLS: log,
  };
  for (const id of ["cache_deps", "check_handlers", "check_entrypoints", "test_handlers"]) {
    writeFileSync(log, "");
    const result = shell(repo, id, env);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.outputs, /exit_code=0/);
    const paths = readFileSync(log, "utf8").split("\0");
    if (id === "cache_deps") {
      assert.ok(paths.includes("--frozen"));
      assert.equal(paths.filter((value) => value.startsWith(functionRoot)).length, 4);
    } else if (id === "check_handlers") {
      assert.ok(paths.includes("--frozen") && paths.includes("--no-remote"));
      assert.ok(paths.includes(oddPath));
      assert.ok(!paths.includes(nestedPath));
      assert.equal(paths.filter((value) => value.startsWith(functionRoot)).length, 7);
    } else if (id === "check_entrypoints") {
      assert.ok(paths.includes("--frozen") && paths.includes("--no-remote"));
      assert.ok(paths.includes(nestedPath));
      assert.equal(paths.filter((value) => value === "CALL").length, 4);
      assert.match(result.outputs, /nested_count=1/);
    } else {
      assert.ok(paths.includes("--frozen") && paths.includes("--no-remote"));
      assert.equal(paths.filter((value) => value.endsWith("_test.ts")).length, 3);
      assert.match(result.outputs, /passed=33/);
    }
    const failed = shell(repo, id, { ...env, EDGE_TEST_DENO_EXIT: "7" });
    assert.equal(failed.status, 7, failed.stderr);
    assert.match(failed.outputs, /exit_code=7/);
  }
});

test("reconcile_account_deletions.yml EXIT trap cleans RESP_FILE cleanly without masking failure exit code", (t) => {
  const repo = fixture(t);
  const mock = repo.write("bin/curl", [
    "#!/usr/bin/env bash",
    "OUT=''",
    "while [ \"$#\" -gt 0 ]; do",
    "  if [ \"$1\" = \"-o\" ]; then OUT=\"$2\"; shift 2; continue; fi",
    "  shift",
    "done",
    "printf '{\"ok\":false}\\n' > \"$OUT\"",
    "printf '%s\\n' \"$OUT\" > \"$EDGE_TEST_RESP_PATH\"",
    "printf '500'",
  ].join("\n") + "\n");
  repo.write("bin/jq", "#!/usr/bin/env bash\nif [[ \"$1\" == \"-r\" ]]; then echo false; else cat \"$2\"; fi\n");
  assert.equal(repo.run(bash, ["-c", "chmod +x bin/curl bin/jq"]).status, 0, mock);
  const respTrack = join(repo.root, "tracked-resp-path").replaceAll("\\", "/");
  const triggerStep = 'export PATH="$PWD/bin:$PATH"\n' + reconcileWorkflow.jobs.reconcile.steps[1].run;
  const runFail = repo.run(bash, ["--noprofile", "--norc", "-c", triggerStep], {
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_SERVICE_ROLE_KEY: "test-key",
    EDGE_TEST_RESP_PATH: respTrack,
  });
  assert.equal(runFail.status, 1);
  const createdTemp = readFileSync(respTrack, "utf8").trim();
  assert.ok(createdTemp.length > 0);
  assert.equal(existsSync(createdTemp), false);
});

test("real repository Edge Functions pass AST audit and match CI EXPECTED_TESTS count", () => {
  const repoRoot = fileURLToPath(new URL("../../..", import.meta.url));
  const auditRun = spawnSync(process.execPath, [cli, "audit"], {
    cwd: repoRoot,
    encoding: "utf8",
    timeout: 30_000,
  });
  assert.equal(auditRun.status, 0, auditRun.stderr + auditRun.stdout);
  assert.equal(
    auditRun.stdout,
    "AST import audit passed: 9 files across 3 registered Edge Functions.\n",
  );

  const listTests = spawnSync(process.execPath, [cli, "list", "tests"], {
    cwd: repoRoot,
    encoding: "utf8",
    timeout: 30_000,
  });
  assert.equal(listTests.status, 0, listTests.stderr);
  const testFiles = listTests.stdout.split("\0").filter(Boolean);
  assert.equal(testFiles.length, 3);

  let actualDenoTests = 0;
  for (const relPath of testFiles) {
    const content = readFileSync(join(repoRoot, relPath), "utf8");
    const matches = content.match(/\bDeno\.test\s*\(/g) ?? [];
    actualDenoTests += matches.length;
  }
  assert.equal(actualDenoTests, 33);

  const expectedMatch = /EXPECTED_TESTS=(\d+)/.exec(step("test_handlers").run);
  assert.ok(expectedMatch, "EXPECTED_TESTS must be defined in test_handlers step");
  assert.equal(Number(expectedMatch[1]), actualDenoTests);
});
