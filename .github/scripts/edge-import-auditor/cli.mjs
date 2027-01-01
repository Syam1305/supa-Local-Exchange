import { lstatSync, readFileSync } from "node:fs";
import { basename, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { auditSource, location, quote } from "./audit.mjs";
import { discover, LayoutError, localFileInInventory, registeredFunctions } from "./inventory.mjs";

const displayRoot = "supabase/functions/";
const decoder = new TextDecoder("utf-8", { fatal: true });

export function runCli(args, root = resolve(displayRoot)) {
  try {
    const [command, argument] = args;
    if (!(command === "audit" && args.length === 1) &&
        !(command === "list" && args.length === 2 &&
          ["sources", "entrypoints", "handlers", "tests"].includes(argument))) {
      throw new Error("Usage: node cli.mjs audit | list <sources|entrypoints|handlers|tests>");
    }

    const inventory = discover(root);
    if (command === "list") {
      const files = inventory[argument];
      if (files.length) process.stdout.write(files.map((file) => displayRoot + file + "\0").join(""));
      return 0;
    }

    const targets = inventory.sources.map((key) => ({
      path: inventory.files.get(key),
      file: displayRoot + key,
      mode: basename(key) === "index.ts" ? "entrypoint" : "handler",
      localFileExists: (specifier) => localFileInInventory(inventory, key, specifier),
    }));
    const exitCode = auditFiles(targets);
    if (exitCode === 0) {
      console.log("AST import audit passed: " + targets.length + " files across " +
        registeredFunctions.length + " registered Edge Functions.");
    }
    return exitCode;
  } catch (error) {
    console.error((error instanceof LayoutError ? "LAYOUT ERROR " : "AUDIT ERROR ") + quote(error.message));
    return error instanceof LayoutError ? 1 : 2;
  }
}

function auditFiles(targets) {
  let hasPolicyError = false;
  let hasAuditError = false;
  for (const { path, file, mode, localFileExists } of targets) {
    try {
      if (!lstatSync(path).isFile()) throw new Error("Source must be a regular file");
      const text = decoder.decode(readFileSync(path));
      const result = auditSource(file, text, mode, localFileExists);
      for (const error of result.syntaxErrors) {
        console.error("PARSER ERROR " + location(error) + ": " + error.message);
        hasAuditError = true;
      }
      for (const error of result.violations) {
        console.error("POLICY " + location(error) + ": " + error.message);
        hasPolicyError = true;
      }
    } catch (error) {
      console.error("AUDIT ERROR " + quote(file) + ": " + quote(error.message));
      hasAuditError = true;
    }
  }
  if (hasAuditError) return 2;
  return hasPolicyError ? 3 : 0;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exitCode = runCli(process.argv.slice(2));
}
