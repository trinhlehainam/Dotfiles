import {
  existsSync, readdirSync, readFileSync, renameSync, rmdirSync, rmSync, writeFileSync, type Dirent,
} from "node:fs";
import path from "node:path";

import type { ReconcileRuntime, ReconcileSummary } from "./reconcile-configs.ts";

// Linux and macOS only. chezmoi renders each include template separately, which is slow, so there it
// reads the shared files in place as externals. Windows keeps the templates: chezmoi documents no
// file URL that works with drive letters.

/** Entries of a chezmoi `.chezmoiexternal` file, keyed by target path. */
type Externals = Record<string, { type: "file"; url: string }>;

/** An expected stop, reported without a stack trace. */
export class StopError extends Error {}

function fileUrl(absolutePath: string): string {
  return `file://${absolutePath.split("/").map(encodeURIComponent).join("/")}`;
}

/** Lists regular files as sorted POSIX paths, skipping names that start with a dot. */
function listFiles(rootDir: string, relativeDir = ""): string[] {
  let entries: Dirent[];
  try {
    entries = readdirSync(path.join(rootDir, relativeDir), { withFileTypes: true });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") {
      return [];
    }
    throw error;
  }

  return entries
    .flatMap((entry) => {
      const relativePath = path.posix.join(relativeDir, entry.name);
      if (entry.isDirectory()) {
        return listFiles(rootDir, relativePath);
      }
      return entry.isFile() && !entry.name.startsWith(".") ? [relativePath] : [];
    })
    .sort();
}

function readIfExists(targetPath: string): string | null {
  try {
    return readFileSync(targetPath, "utf8");
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") {
      throw error;
    }

    return null;
  }
}

/** Replaces the file in one step, so concurrent and interrupted runs never expose partial content. */
function writeFileIfChanged(targetPath: string, content: string): void {
  if (readIfExists(targetPath) !== content) {
    const temporaryPath = `${targetPath}.${process.pid}.tmp`;
    writeFileSync(temporaryPath, content);
    renameSync(temporaryPath, targetPath);
  }
}

function readPreviousTargets(externalsPath: string): string[] {
  try {
    return Object.keys(JSON.parse(readIfExists(externalsPath) ?? "{}") as Externals);
  } catch {
    return [];
  }
}

/** A file in the chezmoi source directory of a shared tool. */
type SourceFile = { legacy: boolean; rawPath: string; sourcePath: string };

/** Path of the target that chezmoi derives from a source path, relative to the same directory. */
export function targetNameFor(sourceName: string): string {
  const parts = sourceName.split("/");
  const file = parts.pop()!;
  const directories = parts.map((name) => name.replace(/^(?:(?:remove|external|exact|private|readonly)_)+/, ""));
  const target = file
    .replace(/^(?:(?:create|modify|remove|run|symlink|encrypted|private|readonly|empty|executable)_)+/, "")
    .replace(/(?:\.literal|\.tmpl)+$/, "");

  return [...directories, target]
    .map((name) => (name.startsWith("dot_") ? `.${name.slice(4)}` : name.replace(/^literal_/, "")))
    .join("/");
}

/** Finds ordinary source files, and the include templates that earlier commits generated here. */
function findSourceFiles({ hostPlatform, tool }: ReconcileRuntime): SourceFile[] {
  return listFiles(hostPlatform.wrapperRoot).flatMap((name) => {
    const sourcePath = path.join(hostPlatform.wrapperRoot, name);
    const wrappedPath = name.replace(/\.tmpl$/, "");
    const include = JSON.stringify(path.posix.join(tool.source, wrappedPath));
    const content = readIfExists(sourcePath);
    if (content === null) {
      return []; // Another run just removed it.
    }

    const legacy = name !== wrappedPath && content === `{{- include ${include} -}}`;
    return [{ legacy, rawPath: legacy ? wrappedPath : targetNameFor(name), sourcePath }];
  });
}

/**
 * `chezmoi merge-all` gives all shared files of one directory the same source path, so each merge
 * would overwrite the one before. Other commands leave at most a file that assertNoLeftovers reports.
 */
function assertMergeAllIsSafe(runtime: ReconcileRuntime, rawPaths: string[]): void {
  const targetRoot = path.join(process.env.CHEZMOI_DEST_DIR ?? runtime.hostHome, runtime.hostPlatform.targetPrefix);
  const outdated = rawPaths.filter(
    (rawPath) =>
      readIfExists(path.join(targetRoot, rawPath)) !== readIfExists(path.join(runtime.rawRoot, rawPath)),
  );
  const clashing = outdated.filter((rawPath) =>
    outdated.some((other) => other !== rawPath && path.dirname(other) === path.dirname(rawPath)),
  );

  if (clashing.length > 0) {
    throw new StopError(
      [
        "`chezmoi merge-all` cannot merge several shared files from one directory. Nothing was changed.",
        ...clashing.map((rawPath) => `  ${path.join(targetRoot, rawPath)}`),
        `To keep an edit made to one of these, first copy it to the same file in ${runtime.rawRoot}`,
        "Then update them. This asks before it overwrites an edited file:",
        `  chezmoi apply ${quote(targetRoot)}`,
      ].join("\n"),
    );
  }
}

function quote(value: string): string {
  return `'${value.replaceAll("'", `'\\''`)}'`;
}

/** Files that make chezmoi reject the source state. They may hold the user's text, so keep them. */
function assertNoLeftovers({ rawRoot }: ReconcileRuntime, sourceFiles: SourceFile[], rawPaths: string[]): void {
  const leftovers = sourceFiles.flatMap(({ legacy, rawPath, sourcePath }) => {
    const stray = path.basename(sourcePath) === "create_empty_";
    if (legacy || !(stray || rawPaths.includes(rawPath))) {
      return [];
    }
    const sharedPath = path.join(rawRoot, stray ? path.dirname(rawPath) : rawPath);
    return [{ sharedPath: stray ? `the right file in ${sharedPath}` : sharedPath, sourcePath }];
  });

  if (leftovers.length > 0) {
    throw new StopError(
      [
        "These files in the chezmoi source clash with shared files. Nothing was changed.",
        "First move any text you want to keep:",
        ...leftovers.map(({ sharedPath, sourcePath }) => `  from ${sourcePath}\n    to ${sharedPath}`),
        "Then delete them:",
        ...leftovers.map(({ sourcePath }) => `  rm ${quote(sourcePath)}`),
      ].join("\n"),
    );
  }
}

/** Runs every time, so that directories left by an interrupted run also go away. */
function pruneEmptyDirectories(dir: string): void {
  try {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (entry.isDirectory()) {
        pruneEmptyDirectories(path.join(dir, entry.name));
      }
    }
    rmdirSync(dir);
  } catch {
    // The directory still has files, or another run already removed it.
  }
}

function overlaps(left: string, right: string): boolean {
  return left === right || left.startsWith(`${right}/`) || right.startsWith(`${left}/`);
}

export function reconcileExternals(
  runtimes: ReconcileRuntime[],
  sourceStateRoot: string,
  removeManifestPath: string,
): ReconcileSummary[] {
  const externalsPath = path.join(path.resolve(sourceStateRoot), ".shared-configs.json");

  // Another run writes the manifest, then the list, then deletes wrappers. Reading in the opposite
  // order means that a file missing from an earlier step is always covered by the next one.
  const sourceFiles = runtimes.map(findSourceFiles);
  const previousTargets = readPreviousTargets(externalsPath);
  const previousRemoveEntries = (readIfExists(removeManifestPath) ?? "").split(/\r?\n/);
  const externals: Externals = {};
  const candidates: string[] = [];

  const summaries = runtimes.map((runtime, index): ReconcileSummary => {
    const { hostHome, hostPlatform, logger, rawRoot, tool } = runtime;
    const ordinary = sourceFiles[index]!.filter(({ legacy }) => !legacy);
    const wrappers = sourceFiles[index]!.filter(({ legacy }) => legacy);
    const prefix = `${hostPlatform.targetPrefix}/`;

    if (!existsSync(rawRoot)) {
      throw new Error(`canonical raw tree not found for tool "${tool.name}": ${rawRoot}`);
    }

    const rawPaths = listFiles(rawRoot);
    assertNoLeftovers(runtime, sourceFiles[index]!, rawPaths);
    if (process.env.CHEZMOI_COMMAND === "merge-all") {
      assertMergeAllIsSafe(runtime, rawPaths);
    }

    for (const rawPath of rawPaths) {
      externals[prefix + rawPath] = {
        type: "file",
        url: fileUrl(path.resolve(rawRoot, rawPath)),
      };
    }

    const previous = new Set([
      ...previousTargets
        .filter((target) => target.startsWith(prefix))
        .map((target) => target.slice(prefix.length)),
      ...wrappers.map(({ rawPath }) => rawPath),
    ]);
    const added = rawPaths.filter((rawPath) => !previous.has(rawPath));
    const removed = [...previous].filter((rawPath) => !rawPaths.includes(rawPath)).sort();
    const moved = new Set(ordinary.map(({ rawPath }) => prefix + rawPath));

    candidates.push(
      ...[
        ...removed.map((rawPath) => prefix + rawPath),
        ...previousRemoveEntries.filter(
          (entry) => entry.startsWith(prefix) && existsSync(path.join(hostHome, entry)),
        ),
      ].filter((entry) => !moved.has(entry)),
    );

    const rawDisplayRoot = path.relative(runtime.repoRoot, rawRoot);
    logger.verbose(`Scanned ${rawPaths.length} raw ${tool.name} file(s)`);
    for (const rawPath of added) {
      logger.verbose(`Added raw file: ${path.join(rawDisplayRoot, rawPath)}`);
    }
    for (const rawPath of removed) {
      logger.verbose(`Removed raw file: ${path.join(rawDisplayRoot, rawPath)}`);
    }

    const { targetRoot } = hostPlatform;
    logger.info(
      `tool=${tool.name} raw=${rawPaths.length} added=${added.length} removed=${removed.length} host=unix target_root=${targetRoot}`,
    );

    return {
      raw: rawPaths.length,
      added: added.length,
      removed: removed.length,
      host: "unix",
      targetRoot,
      toolName: tool.name,
    };
  });

  // chezmoi rejects removing a path that is also a target, or a parent or child of one.
  const targets = Object.keys(externals);
  const removeEntries = [...new Set(candidates)]
    .filter((entry) => !targets.some((target) => overlaps(entry, target)))
    .sort();

  writeFileIfChanged(removeManifestPath, removeEntries.map((entry) => `${entry}\n`).join(""));
  writeFileIfChanged(externalsPath, `${JSON.stringify(externals, null, 1)}\n`);
  for (const { legacy, sourcePath } of sourceFiles.flat()) {
    if (legacy) {
      rmSync(sourcePath, { force: true });
    }
  }
  for (const { hostPlatform } of runtimes) {
    pruneEmptyDirectories(hostPlatform.wrapperRoot);
  }

  return summaries;
}
