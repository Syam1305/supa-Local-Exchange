import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const parserVersion = "5.9.3";
const allowedCodeExtensions = new Set([".ts", ".tsx", ".mts", ".cts", ".js", ".jsx", ".mjs", ".cjs"]);
const allowedJsonModuleExtension = ".json";
const allowedLibDirectives = new Set([
  "dom",
  "dom.iterable",
  "dom.asynciterable",
  "webworker",
  "webworker.importscripts",
  "esnext",
  "deno.ns",
  "deno.window",
  "deno.worker",
  "deno.unstable",
]);
export const approvedEntrypointImport = "@supabase/supabase-js";

let compiler;

function loadCompiler() {
  if (!compiler) {
    const typescript = require("typescript");
    if (typescript.version !== parserVersion) {
      throw new Error("Expected TypeScript " + parserVersion + ", got " + typescript.version);
    }
    compiler = typescript;
  }
  return compiler;
}

export function quote(text) {
  return JSON.stringify(text).replace(/[\u2028-\u202e\u2066-\u2069]/g, (char) =>
    "\\u" + char.charCodeAt(0).toString(16).padStart(4, "0"));
}

function display(text) {
  return quote(text).slice(1, -1);
}

export function location({ file, line, column }) {
  return display(file) + ":" + line + ":" + column;
}

function parse(ts, file, text) {
  // The host exposes only this source. The audit neither resolves nor loads imports.
  const source = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true);
  const options = {
    target: ts.ScriptTarget.Latest,
    allowJs: true,
    checkJs: true,
    noResolve: true,
    noLib: true,
    types: [],
  };
  const host = {
    getSourceFile: (name) => name === file ? source : undefined,
    getDefaultLibFileName: () => "",
    writeFile: () => { throw new Error("Unexpected compiler emit"); },
    getCurrentDirectory: () => "",
    getCanonicalFileName: (name) => name,
    useCaseSensitiveFileNames: () => true,
    getNewLine: () => "\n",
    fileExists: (name) => name === file,
    readFile: (name) => name === file ? text : undefined,
  };
  const program = ts.createProgram([file], options, host);
  const errors = program.getSyntacticDiagnostics(source);
  return { source, errors };
}

function allowedLocalExtension(specifier, allowJsonModule) {
  const extMatch = /\.[^./\\]+$/.exec(specifier);
  const ext = extMatch ? extMatch[0].toLowerCase() : "";
  if (allowedCodeExtensions.has(ext)) return true;
  if (allowJsonModule && ext === allowedJsonModuleExtension) return true;
  return false;
}

function allowedLocal(specifier, allowJsonModule = false) {
  if (!specifier.startsWith("./") || !specifier.isWellFormed()) return false;

  // Reject URL syntax and Windows path aliases before checking the exact on-disk path.
  if (/[%\\:?#\x00-\x1f\x7f]/.test(specifier)) return false;
  const cleanSegments = specifier.slice(2).split("/").every((segment) =>
    segment !== "" && !/[. ]$/.test(segment));
  if (!cleanSegments) return false;
  return allowedLocalExtension(specifier, allowJsonModule);
}

function policyIssue(specifier, mode, allowJsonModule = false) {
  if (mode === "entrypoint" && specifier === approvedEntrypointImport) return undefined;
  if (!allowedLocal(specifier, allowJsonModule) || (mode === "entrypoint" && specifier !== "./handler.ts")) {
    return "Unapproved " + mode + " specifier " + quote(specifier);
  }
  return undefined;
}

function isApprovedLibName(name) {
  if (typeof name !== "string" || !name.isWellFormed()) return false;
  const normalized = name.trim().toLowerCase();
  return allowedLibDirectives.has(normalized) || /^es20(1[5-9]|2[0-9])(?:\.[a-z0-9]+)?$/.test(normalized);
}

function staticPropertyKey(ts, nameNode) {
  if (!nameNode) return undefined;
  if (ts.isIdentifier(nameNode) || ts.isStringLiteral(nameNode)) {
    return nameNode.text;
  }
  return undefined;
}

function hasJsonImportAttribute(ts, optionsExpr) {
  if (!optionsExpr || !ts.isObjectLiteralExpression(optionsExpr)) return false;
  return optionsExpr.properties.some((prop) => {
    if (!ts.isPropertyAssignment(prop)) return false;
    if (staticPropertyKey(ts, prop.name) !== "with") return false;
    if (!ts.isObjectLiteralExpression(prop.initializer)) return false;
    return prop.initializer.properties.some((attr) =>
      ts.isPropertyAssignment(attr) &&
      staticPropertyKey(ts, attr.name) === "type" &&
      ts.isStringLiteral(attr.initializer) &&
      attr.initializer.text === "json");
  });
}

function hasJsonAssertionOnDeclaration(ts, assertClause) {
  if (!assertClause || !assertClause.elements) return false;
  return assertClause.elements.some((el) =>
    staticPropertyKey(ts, el.name) === "type" &&
    ts.isStringLiteral(el.value) &&
    el.value.text === "json");
}

function isValidDynamicImportOptions(ts, expr) {
  if (!expr || !ts.isObjectLiteralExpression(expr) || expr.properties.length === 0) {
    return false;
  }
  for (const prop of expr.properties) {
    if (!ts.isPropertyAssignment(prop)) return false;
    if (staticPropertyKey(ts, prop.name) !== "with") return false;
    if (!ts.isObjectLiteralExpression(prop.initializer) || prop.initializer.properties.length === 0) {
      return false;
    }
    for (const attr of prop.initializer.properties) {
      if (!ts.isPropertyAssignment(attr)) return false;
      const key = staticPropertyKey(ts, attr.name);
      if (key !== "type") return false;
      if (!ts.isStringLiteral(attr.initializer) || attr.initializer.text !== "json") {
        return false;
      }
    }
  }
  return true;
}

function extractDenoTypeTarget(rawTail) {
  const trimmed = rawTail.trim();
  if (!trimmed.startsWith("=")) return undefined;
  const rhs = trimmed.slice(1).trim();
  if (rhs.startsWith('"')) {
    const end = rhs.indexOf('"', 1);
    return end >= 1 ? rhs.slice(1, end) : undefined;
  }
  if (rhs.startsWith("'")) {
    const end = rhs.indexOf("'", 1);
    return end >= 1 ? rhs.slice(1, end) : undefined;
  }
  const unquoted = /^([^\s*]+)/.exec(rhs);
  return unquoted ? unquoted[1] : undefined;
}

export function auditSource(file, text, mode, localFileExists = () => true) {
  if (mode !== "entrypoint" && mode !== "handler") throw new Error("Invalid audit mode");

  const extMatch = /\.[^./\\]+$/.exec(file);
  const ext = extMatch ? extMatch[0].toLowerCase() : "";
  if (!allowedCodeExtensions.has(ext)) {
    return {
      imports: [],
      violations: [],
      syntaxErrors: [{ file, line: 1, column: 1, message: "Unsupported file extension " + quote(ext || "<none>") }],
    };
  }

  const ts = loadCompiler();
  const { source, errors } = parse(ts, file, text);
  const imports = [];
  const violations = [];
  const syntaxErrors = [];

  function at(position) {
    const safePos = Math.max(0, Math.min(position, source.text.length));
    const { line, character } = source.getLineAndCharacterOfPosition(safePos);
    return { file, line: line + 1, column: character + 1 };
  }

  function syntaxError(position, message) {
    syntaxErrors.push({ ...at(position), message });
  }

  for (const error of errors) {
    syntaxError(error.start ?? 0, "TS" + error.code + " " +
      display(ts.flattenDiagnosticMessageText(error.messageText, "\n")));
  }
  if (syntaxErrors.length) return { imports, violations, syntaxErrors };

  function record(kind, position, specifier, allowJsonModule = false) {
    const target = at(position);
    imports.push({ ...target, kind, specifier });

    let message;
    if (specifier === undefined) {
      message = kind + " must use a single static string literal";
    } else {
      message = policyIssue(specifier, mode, allowJsonModule);
      if (!message && specifier !== approvedEntrypointImport && !localFileExists(specifier)) {
        message = "Local specifier must name an exact file inside this function: " + quote(specifier);
      }
    }
    if (message) violations.push({ ...target, kind, message });
  }

  function literal(expression, allowTemplate = false) {
    if (expression && (ts.isStringLiteral(expression) ||
      (allowTemplate && ts.isNoSubstitutionTemplateLiteral(expression)))) {
      // Compiler-provided text is the cooked value of the literal.
      return expression.text;
    }
    return undefined;
  }

  function recordNode(kind, parent, expression, allowTemplate = false, allowJsonModule = false) {
    record(kind, (expression ?? parent).getStart(source), literal(expression, allowTemplate), allowJsonModule);
  }

  const visited = new Set();
  const commentRanges = new Map();

  function collectComments(pos) {
    const leading = ts.getLeadingCommentRanges(text, pos);
    if (leading) {
      for (const range of leading) commentRanges.set(range.pos, range);
    }
    const trailing = ts.getTrailingCommentRanges(text, pos);
    if (trailing) {
      for (const range of trailing) commentRanges.set(range.pos, range);
    }
  }

  function visit(node) {
    if (!node || visited.has(node)) return;
    visited.add(node);
    collectComments(node.pos);
    collectComments(node.end);

    if (ts.isImportDeclaration(node)) {
      const allowJson = hasJsonAssertionOnDeclaration(ts, node.attributes);
      recordNode(node.importClause?.isTypeOnly ? "type-import" : "import", node, node.moduleSpecifier, false, allowJson);
    } else if (ts.isExportDeclaration(node) && node.moduleSpecifier) {
      const allowJson = hasJsonAssertionOnDeclaration(ts, node.attributes);
      recordNode(node.isTypeOnly ? "type-export" : "export", node, node.moduleSpecifier, false, allowJson);
    } else if (ts.isImportEqualsDeclaration(node) && ts.isExternalModuleReference(node.moduleReference)) {
      recordNode("import-equals", node, node.moduleReference.expression);
    } else if (ts.isImportTypeNode(node)) {
      recordNode("import-type", node, ts.isLiteralTypeNode(node.argument) ? node.argument.literal : node.argument);
    } else if (ts.isModuleDeclaration(node) && ts.isStringLiteral(node.name)) {
      recordNode("module-declaration", node, node.name);
    } else if (typeof ts.isJSDocImportTag === "function" && ts.isJSDocImportTag(node)) {
      recordNode("jsdoc-import", node, node.moduleSpecifier);
    } else if (ts.isCallExpression(node)) {
      const { expression, arguments: args } = node;
      if (expression.kind === ts.SyntaxKind.ImportKeyword) {
        if (node.questionDotToken || node.typeArguments || args.length < 1 ||
            args.length > 2 || args.some(ts.isSpreadElement)) {
          syntaxError(node.getStart(source), "Invalid dynamic import argument list");
        } else {
          const allowJson = args.length === 2 && hasJsonImportAttribute(ts, args[1]);
          recordNode("dynamic-import", node, args[0], true, allowJson);
          if (args.length === 2 && !isValidDynamicImportOptions(ts, args[1])) {
            const target = at(args[1].getStart(source));
            violations.push({
              ...target,
              kind: "dynamic-import-options",
              message: 'dynamic import() options must be a static { with: { type: "json" } } object literal',
            });
          }
        }
      } else if (ts.isIdentifier(expression) && expression.text === "require") {
        // CommonJS-style calls can load a module under Deno/Node as well.
        recordNode("require", node, args.length === 1 ? args[0] : undefined);
      }
    }
    if (Array.isArray(node.jsDoc)) {
      for (const jsDocNode of node.jsDoc) visit(jsDocNode);
    }
    ts.forEachChild(node, visit);
  }

  for (const directive of source.referencedFiles) {
    record("reference-path", directive.pos, directive.fileName);
  }
  for (const directive of source.typeReferenceDirectives) {
    record("reference-types", directive.pos, directive.fileName);
  }
  for (const directive of source.libReferenceDirectives ?? []) {
    if (!isApprovedLibName(directive.fileName)) {
      const target = at(directive.pos);
      imports.push({ ...target, kind: "reference-lib", specifier: directive.fileName });
      violations.push({
        ...target,
        kind: "reference-lib",
        message: "Unapproved triple-slash lib reference " + quote(directive.fileName),
      });
    }
  }
  if (source.hasNoDefaultLib) {
    const target = at(0);
    violations.push({
      ...target,
      kind: "no-default-lib",
      message: "Triple-slash no-default-lib directive is prohibited",
    });
  }

  visit(source);

  // Inspect parser-verified comment tokens (never strings, templates, or regexes)
  // for Deno type and JSX compiler pragma directives.
  const sortedComments = [...commentRanges.values()].sort((a, b) => a.pos - b.pos);
  for (const range of sortedComments) {
    const rawComment = text.slice(range.pos, range.end);
    let body = rawComment;
    if (rawComment.startsWith("//")) {
      body = rawComment.slice(2);
    } else if (rawComment.startsWith("/*")) {
      body = rawComment.slice(2, rawComment.endsWith("*/") ? -2 : undefined);
    }
    let lineOffset = range.pos + (rawComment.startsWith("//") || rawComment.startsWith("/*") ? 2 : 0);
    for (const rawLine of body.split(/\r\n|\r|\n|\u2028|\u2029/)) {
      const cleaned = rawLine.replace(/^\s*\*?\s?/, "");
      const denoTypeMatch = /(?:^|\s)@(deno-types|ts-types)\b(.*)$/.exec(cleaned);
      if (denoTypeMatch) {
        const tail = denoTypeMatch[2];
        if (/^\s*=/.test(tail) || /^\s*["']/.test(tail)) {
          const directiveName = denoTypeMatch[1];
          const specifier = extractDenoTypeTarget(tail);
          record(directiveName, lineOffset + denoTypeMatch.index, specifier);
        }
      }
      const jsxMatch = /(?:^|\s)@jsxImportSource\b(.*)$/.exec(cleaned);
      if (jsxMatch) {
        const argMatch = /^\s+([^\s*]+)/.exec(jsxMatch[1]);
        record("jsx-import-source", lineOffset + jsxMatch.index, argMatch ? argMatch[1] : undefined);
      }
      lineOffset += rawLine.length + 1;
    }
  }

  return { imports, violations, syntaxErrors };
}
