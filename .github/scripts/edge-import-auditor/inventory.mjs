import { lstatSync, readdirSync, readFileSync } from "node:fs";
import { dirname, join, posix } from "node:path";
import { quote } from "./audit.mjs";

export const registeredFunctions = Object.freeze([
  "expire-stale-allocations",
  "reconcile-account-deletions",
  "request-account-deletion",
]);
export const approvedSupabaseNpmPackage = "npm:@supabase/supabase-js@2.121.0";
const codeExtensions = new Set([".ts", ".tsx", ".mts", ".cts", ".js", ".jsx", ".mjs", ".cjs"]);
const utf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

export class LayoutError extends Error {}

function entries(directory) {
  return readdirSync(directory, { encoding: "buffer" }).sort(Buffer.compare).map((name) => utf8.decode(name));
}

function readRealJson(filePath, label) {
  let stats;
  try {
    stats = lstatSync(filePath);
  } catch {
    throw new LayoutError("Missing required " + label + " at " + quote("supabase/functions/" + label));
  }
  if (stats.isSymbolicLink() || !stats.isFile()) {
    throw new LayoutError(label + " must be a regular non-symlink file");
  }
  try {
    return JSON.parse(utf8.decode(readFileSync(filePath)));
  } catch (error) {
    throw new LayoutError("Invalid JSON/UTF-8 in " + label + ": " + error.message);
  }
}

export function validateDenoManifestAndLock(root) {
  const denoConfig = readRealJson(join(root, "deno.json"), "deno.json");
  const allowedTopKeys = new Set(["lock", "compilerOptions", "imports"]);
  for (const key of Object.keys(denoConfig)) {
    if (!allowedTopKeys.has(key)) {
      throw new LayoutError("Unexpected deno.json top-level key " + quote(key));
    }
  }
  if (!denoConfig.lock || denoConfig.lock.frozen !== true) {
    throw new LayoutError("deno.json must enforce lock.frozen = true");
  }
  if (!denoConfig.compilerOptions || denoConfig.compilerOptions.checkJs !== true) {
    throw new LayoutError("deno.json must enforce compilerOptions.checkJs = true");
  }
  const importKeys = Object.keys(denoConfig.imports ?? {});
  if (
    importKeys.length !== 1 ||
    importKeys[0] !== "@supabase/supabase-js" ||
    denoConfig.imports["@supabase/supabase-js"] !== approvedSupabaseNpmPackage
  ) {
    throw new LayoutError(
      "deno.json imports must strictly pin @supabase/supabase-js to " + quote(approvedSupabaseNpmPackage),
    );
  }

  const denoLock = readRealJson(join(root, "deno.lock"), "deno.lock");
  if (denoLock.version !== "4") {
    throw new LayoutError("deno.lock must use lockfile version 4");
  }
  if (denoLock.remote || denoLock.redirects || denoLock.jsr) {
    throw new LayoutError("deno.lock must not contain unpinned remote, redirect, or jsr entries");
  }
  const specifiers = denoLock.specifiers ?? {};
  const specKeys = Object.keys(specifiers);
  if (
    specKeys.length !== 1 ||
    specKeys[0] !== approvedSupabaseNpmPackage ||
    specifiers[approvedSupabaseNpmPackage] !== "2.121.0"
  ) {
    throw new LayoutError("deno.lock specifiers must match exact pinned " + quote(approvedSupabaseNpmPackage));
  }
  const workspaceDeps = denoLock.workspace?.dependencies ?? [];
  if (workspaceDeps.length !== 1 || workspaceDeps[0] !== approvedSupabaseNpmPackage) {
    throw new LayoutError("deno.lock workspace.dependencies must match " + quote(approvedSupabaseNpmPackage));
  }
  const npmEntries = Object.entries(denoLock.npm ?? {});
  if (npmEntries.length === 0) {
    throw new LayoutError("deno.lock must contain integrity-locked npm packages");
  }
  for (const [pkg, meta] of npmEntries) {
    if (!meta || typeof meta.integrity !== "string" || !meta.integrity.startsWith("sha512-")) {
      throw new LayoutError("deno.lock npm package " + quote(pkg) + " missing SHA-512 integrity");
    }
  }
}

export function discover(root) {
  const required = new Set(registeredFunctions);
  const files = new Map();
  const sources = [];
  const entrypoints = [];
  const handlers = [];
  const tests = [];

  function visit(directory, relative) {
    for (const name of entries(directory)) {
      const path = join(directory, name);
      const key = relative ? relative + "/" + name : name;
      const stats = lstatSync(path);
      if (stats.isSymbolicLink()) throw new LayoutError("Symlink or junction in Edge Functions: " + quote(key));
      if (stats.isDirectory()) {
        if (!relative && !required.delete(name)) {
          throw new LayoutError("Unregistered Edge Function directory " + quote(key));
        }
        visit(path, key);
        continue;
      }

      if (!stats.isFile()) throw new LayoutError("Unsupported filesystem entry " + quote(key));
      files.set(key, path);

      const extension = posix.extname(name);
      if (!codeExtensions.has(extension.toLowerCase())) continue;
      if (!relative) throw new LayoutError("Root-level script under supabase/functions: " + quote(key));
      if (extension !== extension.toLowerCase()) {
        throw new LayoutError("Source extension must use lowercase: " + quote(key));
      }

      sources.push(key);
      (name === "index.ts" ? entrypoints : handlers).push(key);
      if (name.endsWith("_test.ts")) tests.push(key);
    }
  }

  if (!lstatSync(dirname(root)).isDirectory() || !lstatSync(root).isDirectory()) {
    throw new LayoutError("supabase and supabase/functions must be real directories");
  }
  validateDenoManifestAndLock(root);
  visit(root, "");

  for (const name of registeredFunctions) {
    if (required.has(name)) throw new LayoutError("Missing registered Edge Function directory " + quote(name));
    if (!files.has(name + "/index.ts")) throw new LayoutError("Missing required entrypoint " + quote(name + "/index.ts"));
    if (!tests.some((file) => file.startsWith(name + "/"))) {
      throw new LayoutError("No *_test.ts file in " + quote(name));
    }
  }

  return { files, sources, entrypoints, handlers, tests };
}

export function localFileInInventory(inventory, importer, specifier) {
  const target = posix.join(posix.dirname(importer), specifier);
  return target.split("/")[0] === importer.split("/")[0] && inventory.files.has(target);
}
