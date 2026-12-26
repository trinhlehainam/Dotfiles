import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { parseArgs } from "node:util";

import {
  resolveBasePaths,
  tokenizeShellWords,
} from "./chezmoi-paths.ts";
import { type ToolConfig, tools as defaultTools, validateToolRegistry } from "./tools.config.ts";

export {
  resolveBasePaths,
  resolvePathOverrides,
  tokenizeShellWords,
} from "./chezmoi-paths.ts";
export type { PathOverrides } from "./chezmoi-paths.ts";

export type PlatformKind = "unix" | "windows";
export type LogMode = "info" | "verbose" | "debug";

type LogLevel = "ERROR" | "INFO" | "VERBOSE" | "DEBUG";

type PlatformConfig = {
  kind: PlatformKind;
  wrapperRoot: string;
  targetPrefix: string;
  targetRoot: string;
};

/** A generated plain copy of one raw file. Its key is its POSIX path relative to `sourceStateRoot`. */
type ExpectedCopy = {
  data: Buffer;
  hash: string;
  key: string;
  platform: PlatformConfig;
  rawPath: string;
};

/** Hashes this script may have left in each copy: one normally, two while a run is replacing it. */
type CopyState = Map<string, string[]>;

type FileChange = {
  /** Contents seen while planning; `null` when the file did not exist. */
  before: Buffer | null;
  key: string;
};

type Conflict = {
  key: string;
  rawPath: string;
  reason: string;
};

type ToolPlan = {
  conflicts: Conflict[];
  deletes: FileChange[];
  emptyDirectories: boolean;
  removeEntries: Set<string>;
  runtime: ReconcileRuntime;
  summary: ReconcileSummary;
  addedRawPaths: string[];
  removedRawPaths: string[];
  writes: Array<FileChange & { copy: ExpectedCopy }>;
};

type Plan = {
  finalState: CopyState;
  manifest: string;
  manifestChanged: boolean;
  previousState: CopyState;
  stateChanged: boolean;
  tools: ToolPlan[];
};

type ReconcileRuntime = {
  hostKind: PlatformKind;
  hostHome: string;
  hostPlatform: PlatformConfig;
  logMode: LogMode;
  logPrefix: string;
  platforms: PlatformConfig[];
  platformConfigs: Record<PlatformKind, PlatformConfig>;
  rawRoot: string;
  removeManifestPath: string;
  repoRoot: string;
  sourceStateRoot: string;
  tool: ToolConfig;
  logger: Logger;
};

type Logger = {
  error: (message: string) => void;
  info: (message: string) => void;
  verbose: (message: string) => void;
  debug: (message: string) => void;
};

type LogWriters = {
  stdout: (line: string) => void;
  stderr: (line: string) => void;
  now: () => Date;
};

export type ReconcileOptions = {
  hostHome?: string;
  hostKind?: PlatformKind;
  logMode?: LogMode;
  now?: () => Date;
  rawRoot?: string;
  removeManifestPath?: string;
  repoRoot?: string;
  sourceStateRoot?: string;
  stderr?: (line: string) => void;
  stdout?: (line: string) => void;
};

export type ReconcileSummary = {
  added: number;
  host: PlatformKind;
  raw: number;
  removed: number;
  targetRoot: string;
  toolName: string;
};

export type ReconcileAllSummary = {
  tools: ReconcileSummary[];
};

export type RunCliOptions = ReconcileOptions & {
  exit?: (code: number) => void;
};

const defaultRepoRoot = path.resolve(import.meta.dir, "..");
const defaultHostKind: PlatformKind = process.platform === "win32" ? "windows" : "unix";

export function resolveLogMode(rawChezMoiArgs: string): LogMode {
  const { values } = parseArgs({
    args: tokenizeShellWords(rawChezMoiArgs),
    options: {
      verbose: { type: "boolean", short: "v", default: false },
      debug: { type: "boolean", default: false },
    },
    strict: false,
    allowPositionals: true,
  });

  return values.debug ? "debug" : values.verbose ? "verbose" : "info";
}

function createPlatformConfigs(
  tool: ToolConfig,
  sourceStateRoot: string,
  hostHome: string,
): Record<PlatformKind, PlatformConfig> {
  return {
    unix: {
      kind: "unix",
      wrapperRoot: path.join(sourceStateRoot, ...tool.targets.unix.wrapperRoot.split("/")),
      targetPrefix: tool.targets.unix.targetPrefix,
      targetRoot: path.join(hostHome, ...tool.targets.unix.targetPrefix.split("/")),
    },
    windows: {
      kind: "windows",
      wrapperRoot: path.join(sourceStateRoot, ...tool.targets.windows.wrapperRoot.split("/")),
      targetPrefix: tool.targets.windows.targetPrefix,
      targetRoot: path.join(hostHome, ...tool.targets.windows.targetPrefix.split("/")),
    },
  };
}

function formatTimestamp(date: Date = new Date()): string {
  const pad = (value: number): string => value.toString().padStart(2, "0");

  return [
    date.getFullYear(),
    pad(date.getMonth() + 1),
    pad(date.getDate()),
  ].join("-") +
    ` ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
}

function shouldLog(logMode: LogMode, level: LogLevel): boolean {
  const modeRank: Record<LogMode, number> = {
    info: 1,
    verbose: 2,
    debug: 3,
  };
  const levelRank: Record<Exclude<LogLevel, "ERROR">, number> = {
    INFO: 1,
    VERBOSE: 2,
    DEBUG: 3,
  };

  if (level === "ERROR") {
    return true;
  }

  return modeRank[logMode] >= levelRank[level];
}

function createLogger(logPrefix: string, logMode: LogMode, writers: LogWriters): Logger {
  function write(level: LogLevel, message: string): void {
    if (!shouldLog(logMode, level)) {
      return;
    }

    const line = `[${formatTimestamp(writers.now())}] ${level}: ${logPrefix} ${message}\n`;
    const writer = level === "ERROR" ? writers.stderr : writers.stdout;
    writer(line);
  }

  return {
    error: (message) => write("ERROR", message),
    info: (message) => write("INFO", message),
    verbose: (message) => write("VERBOSE", message),
    debug: (message) => write("DEBUG", message),
  };
}

function createRuntime(tool: ToolConfig, options: ReconcileOptions = {}): ReconcileRuntime {
  const { repoRoot, sourceStateRoot } = resolveBasePaths(options, defaultRepoRoot);
  const hostHome = options.hostHome ?? os.homedir();
  const hostKind = options.hostKind ?? defaultHostKind;
  const logMode = options.logMode ?? resolveLogMode(process.env.CHEZMOI_ARGS ?? "");
  const platformConfigs = createPlatformConfigs(tool, sourceStateRoot, hostHome);
  const hostPlatform = platformConfigs[hostKind];
  const logPrefix = `[reconcile-configs/${tool.name}]`;
  const writers: LogWriters = {
    stdout: options.stdout ?? ((line) => process.stdout.write(line)),
    stderr: options.stderr ?? ((line) => process.stderr.write(line)),
    now: options.now ?? (() => new Date()),
  };

  if (hostPlatform === undefined) {
    throw new Error(`unsupported host platform: ${hostKind}`);
  }

  return {
    hostKind,
    hostHome,
    hostPlatform,
    logMode,
    logPrefix,
    platforms: Object.values(platformConfigs),
    platformConfigs,
    rawRoot: options.rawRoot ?? path.join(sourceStateRoot, ...tool.source.split("/")),
    removeManifestPath:
      options.removeManifestPath ?? path.join(sourceStateRoot, ".chezmoiremove"),
    repoRoot,
    sourceStateRoot,
    tool,
    logger: createLogger(logPrefix, logMode, writers),
  };
}

function toPosixPath(value: string): string {
  return value.split(path.sep).join(path.posix.sep);
}

function fromPosixPath(value: string): string {
  return value.split(path.posix.sep).join(path.sep);
}

function displayRepoPath(runtime: ReconcileRuntime, targetPath: string): string {
  return toPosixPath(path.relative(runtime.repoRoot, targetPath));
}

function displayRawPath(runtime: ReconcileRuntime, relativePath: string): string {
  return displayRepoPath(runtime, path.join(runtime.rawRoot, fromPosixPath(relativePath)));
}

function displayCopyPath(runtime: ReconcileRuntime, key: string): string {
  return displayRepoPath(runtime, path.join(runtime.sourceStateRoot, fromPosixPath(key)));
}

export class ReconcileConflictError extends Error {
  override name = "ReconcileConflictError";
}

/**
 * Source name of the copy of a raw file. Attributes such as `executable_` keep their meaning, but
 * chezmoi would run a copy ending in `.tmpl` as a template, so `.literal` stops suffix parsing.
 */
export function copyNameFor(rawRelativePath: string): string {
  return rawRelativePath.endsWith(".tmpl") ? `${rawRelativePath}.literal` : rawRelativePath;
}

/**
 * Target path that chezmoi derives from a source path.
 * https://www.chezmoi.io/reference/source-state-attributes/
 */
export function targetNameFor(sourceRelativePath: string): string {
  const parts = sourceRelativePath.split("/");
  const file = parts.pop() ?? "";
  const unprefix = (name: string): string =>
    name.startsWith("dot_") ? `.${name.slice(4)}` : name.replace(/^literal_/, "");
  const directories = parts.map((name) =>
    unprefix(name.replace(/^(?:remove_)?(?:external_)?(?:exact_)?(?:private_)?(?:readonly_)?/, "")),
  );
  const target = unprefix(
    file.replace(
      /^(?:run_(?:once_|onchange_)?(?:before_|after_)?|(?:remove|symlink)_|(?:create_|modify_)?(?:encrypted_)?(?:private_)?(?:readonly_)?(?:empty_)?(?:executable_)?)/,
      "",
    ),
  ).replace(/(?:\.literal|(?:\.literal)?\.tmpl)$/, "");

  return [...directories, target].join("/");
}

/** Text of the include template that earlier versions generated as `<raw path>.tmpl`. */
function legacyWrapperContent(toolSource: string, rawRelativePath: string): string {
  return `{{- include ${JSON.stringify(path.posix.join(toolSource, rawRelativePath))} -}}`;
}

function hashOf(data: Buffer): string {
  return createHash("sha256").update(data).digest("hex");
}

function readIfExists(targetPath: string): Buffer | null {
  try {
    return fs.readFileSync(targetPath);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") {
      throw error;
    }

    return null;
  }
}

/** Lists regular files as sorted POSIX paths, skipping dotfiles, which chezmoi ignores. */
function listFiles(rootDir: string): { emptyDirectories: boolean; files: string[] } {
  const files: string[] = [];
  let emptyDirectories = false;

  function walk(relativeDir: string): void {
    const entries = fs.readdirSync(path.join(rootDir, relativeDir), { withFileTypes: true });
    emptyDirectories ||= relativeDir !== "" && entries.length === 0;

    for (const entry of entries) {
      const relativePath = relativeDir === "" ? entry.name : `${relativeDir}/${entry.name}`;

      if (entry.isDirectory()) {
        walk(relativePath);
      } else if (entry.isFile() && !entry.name.startsWith(".")) {
        files.push(relativePath);
      }
    }
  }

  if (fs.existsSync(rootDir)) {
    walk("");
  }

  return { emptyDirectories, files: files.sort() };
}

function pruneEmptyDirectories(rootDir: string): void {
  function prune(currentDir: string): void {
    for (const entry of fs.readdirSync(currentDir, { withFileTypes: true })) {
      if (entry.isDirectory()) {
        prune(path.join(currentDir, entry.name));
      }
    }

    if (currentDir !== rootDir && fs.readdirSync(currentDir).length === 0) {
      fs.rmdirSync(currentDir);
    }
  }

  if (fs.existsSync(rootDir)) {
    prune(rootDir);
  }
}

// chezmoi ignores dot directories in the source state. The directory also carries its own
// .gitignore, so it stays out of `git status` when an older commit is checked out.
function stateDirFor(sourceStateRoot: string): string {
  return path.join(sourceStateRoot, ".reconcile");
}

function statePathFor(sourceStateRoot: string): string {
  return path.join(stateDirFor(sourceStateRoot), "state.json");
}

function readState(sourceStateRoot: string): CopyState {
  const content = readIfExists(statePathFor(sourceStateRoot));

  if (content === null) {
    return new Map();
  }

  try {
    return new Map(Object.entries(JSON.parse(content.toString()) as Record<string, string[]>));
  } catch {
    // Without a record, copies that match their raw file are adopted and all others are conflicts.
    return new Map();
  }
}

function serializeState(state: CopyState): string {
  return `${JSON.stringify(Object.fromEntries([...state].sort(([a], [b]) => (a < b ? -1 : 1))), null, 1)}\n`;
}

/** Replaces a file so that an interrupted run leaves either the old or the new contents. */
function writeAtomically(sourceStateRoot: string, targetPath: string, data: Buffer | string): void {
  fs.mkdirSync(path.dirname(targetPath), { recursive: true });

  // `chezmoi edit` opens a hard link. Replacing the file would detach the link and lose the edit.
  if ((fs.statSync(targetPath, { throwIfNoEntry: false })?.nlink ?? 1) > 1) {
    fs.writeFileSync(targetPath, data);
    return;
  }

  const temporaryPath = path.join(stateDirFor(sourceStateRoot), "pending.tmp");
  fs.writeFileSync(temporaryPath, data);

  try {
    fs.renameSync(temporaryPath, targetPath);
  } catch {
    // Windows refuses to replace a file that another process holds open.
    fs.writeFileSync(targetPath, data);
    fs.rmSync(temporaryPath, { force: true });
  }
}

/** Serializes writers. The operating system releases the SQLite lock if a run is killed. */
async function withLock<T>(sourceStateRoot: string, action: () => T): Promise<T> {
  const stateDir = stateDirFor(sourceStateRoot);
  fs.mkdirSync(stateDir, { recursive: true });

  const { Database } = await import("bun:sqlite");
  const database = new Database(path.join(stateDir, "lock.sqlite"), { create: true });

  try {
    database.exec("PRAGMA busy_timeout = 30000");
    database.exec("BEGIN EXCLUSIVE");
    return action();
  } finally {
    database.close();
  }
}

function readRemoveEntries(removeManifestPath: string): string[] {
  return (readIfExists(removeManifestPath)?.toString() ?? "")
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line.length > 0 && !line.startsWith("#"));
}

function planTool(
  runtime: ReconcileRuntime,
  state: CopyState,
  finalState: CopyState,
  previousRemoveEntries: string[],
): ToolPlan {
  const { rawRoot, tool } = runtime;

  if (!fs.existsSync(rawRoot)) {
    throw new Error(`canonical raw tree not found for tool "${tool.name}": ${rawRoot}`);
  }

  const rawPaths = listFiles(rawRoot).files;
  const rawPathSet = new Set(rawPaths);
  const rawFiles = rawPaths.map((rawPath) => {
    const data = fs.readFileSync(path.join(rawRoot, fromPosixPath(rawPath)));
    return { data, hash: hashOf(data), rawPath };
  });

  const conflicts: Conflict[] = [];
  const deletes: FileChange[] = [];
  const writes: ToolPlan["writes"] = [];
  const existingRawPaths = new Set<string>();
  const removedRawPaths = new Set<string>();
  const removeEntries = new Set<string>();
  const hostTargets = new Set<string>();
  let emptyDirectories = false;

  for (const platform of runtime.platforms) {
    const rootKey = tool.targets[platform.kind].wrapperRoot;
    const listing = listFiles(platform.wrapperRoot);
    const unexpected = new Set(listing.files);
    const copiesByTarget = new Map<string, ExpectedCopy>();
    const isHost = platform.kind === runtime.hostKind;
    emptyDirectories ||= listing.emptyDirectories;

    for (const { data, hash, rawPath } of rawFiles) {
      const name = copyNameFor(rawPath);
      const key = `${rootKey}/${name}`;
      const copy: ExpectedCopy = { data, hash, key, platform, rawPath };
      const target = targetNameFor(name);
      const duplicate = copiesByTarget.get(target);

      if (duplicate !== undefined) {
        conflicts.push({
          key,
          rawPath,
          reason: `deploys to the same target as ${displayRawPath(runtime, duplicate.rawPath)}`,
        });
        continue;
      }

      copiesByTarget.set(target, copy);
      finalState.set(key, [hash]);
      if (isHost) {
        hostTargets.add(`${platform.targetPrefix}/${target}`);
      }

      // Use the listing, not a lookup, so that a rename that changes only case is seen on
      // case-insensitive file systems.
      if (!unexpected.delete(name)) {
        const copyPath = path.join(platform.wrapperRoot, fromPosixPath(name));
        if (fs.lstatSync(copyPath, { throwIfNoEntry: false })?.isSymbolicLink()) {
          conflicts.push({ key, rawPath, reason: "was replaced by a symbolic link" });
        } else {
          writes.push({ before: null, copy, key });
        }
        continue;
      }

      existingRawPaths.add(rawPath);
      const current = fs.readFileSync(path.join(platform.wrapperRoot, fromPosixPath(name)));
      if (current.equals(data)) {
        continue;
      }

      if (state.get(key)?.includes(hashOf(current))) {
        writes.push({ before: current, copy, key });
      } else {
        conflicts.push({ key, rawPath, reason: "was edited" });
      }
    }

    const markStale = (rawPath: string, name: string): void => {
      removedRawPaths.add(rawPath);
      if (isHost) {
        removeEntries.add(`${platform.targetPrefix}/${targetNameFor(name)}`);
      }
    };

    for (const name of unexpected) {
      const key = `${rootKey}/${name}`;
      const current = fs.readFileSync(path.join(platform.wrapperRoot, fromPosixPath(name)));
      const recorded = state.get(key);

      if (recorded !== undefined) {
        const rawPath = name.replace(/\.tmpl\.literal$/, ".tmpl");
        if (recorded.includes(hashOf(current))) {
          deletes.push({ before: current, key });
        } else {
          conflicts.push({ key, rawPath, reason: "was edited, but its raw file is gone" });
        }
        continue;
      }

      const legacyRawPath = name.replace(/\.tmpl$/, "");
      if (
        legacyRawPath !== name &&
        current.toString() === legacyWrapperContent(tool.source, legacyRawPath)
      ) {
        deletes.push({ before: current, key });
        if (rawPathSet.has(legacyRawPath)) {
          existingRawPaths.add(legacyRawPath);
        } else {
          markStale(legacyRawPath, name);
        }
        continue;
      }

      // Not generated here, for example `chezmoi add` of a new file. Leave it alone unless
      // chezmoi would reject it as a second source for a generated target.
      const copy = copiesByTarget.get(targetNameFor(name));
      if (copy !== undefined) {
        conflicts.push({
          key,
          rawPath: copy.rawPath,
          reason: "was not generated, but deploys to the same target as the raw file",
        });
      }
    }

    // Use the record even when the copy is already gone, so an interrupted run or a deleted copy
    // still removes the deployed file.
    for (const key of state.keys()) {
      if (key.startsWith(`${rootKey}/`) && !finalState.has(key)) {
        const name = key.slice(rootKey.length + 1);
        markStale(name.replace(/\.tmpl\.literal$/, ".tmpl"), name);
      }
    }
  }

  for (const entry of previousRemoveEntries) {
    if (
      entry.startsWith(`${runtime.hostPlatform.targetPrefix}/`) &&
      fs.existsSync(path.join(runtime.hostHome, fromPosixPath(entry)))
    ) {
      removeEntries.add(entry);
    }
  }
  for (const target of hostTargets) {
    removeEntries.delete(target);
  }

  const addedRawPaths = rawPaths.filter((rawPath) => !existingRawPaths.has(rawPath));

  return {
    addedRawPaths,
    conflicts,
    deletes,
    emptyDirectories,
    removeEntries,
    removedRawPaths: [...removedRawPaths].sort(),
    runtime,
    summary: {
      raw: rawPaths.length,
      added: addedRawPaths.length,
      removed: removedRawPaths.size,
      host: runtime.hostKind,
      targetRoot: runtime.hostPlatform.targetRoot,
      toolName: tool.name,
    },
    writes,
  };
}

/** Reads everything and writes nothing. */
function createPlan(
  runtimes: ReconcileRuntime[],
  sourceStateRoot: string,
  removeManifestPath: string,
): Plan {
  const previousState = readState(sourceStateRoot);
  const finalState: CopyState = new Map();
  const previousRemoveEntries = readRemoveEntries(removeManifestPath);
  const tools = runtimes.map((runtime) =>
    planTool(runtime, previousState, finalState, previousRemoveEntries),
  );

  const roots = runtimes.flatMap(({ tool }) =>
    Object.values(tool.targets).map(({ wrapperRoot }) => `${wrapperRoot}/`),
  );
  for (const [key, hashes] of previousState) {
    if (!roots.some((root) => key.startsWith(root))) {
      finalState.set(key, hashes);
    }
  }

  const removeEntries = [...new Set(tools.flatMap((tool) => [...tool.removeEntries]))].sort();
  const manifest = removeEntries.map((entry) => `${entry}\n`).join("");

  return {
    finalState,
    manifest,
    manifestChanged: readIfExists(removeManifestPath)?.toString() !== manifest,
    previousState,
    stateChanged: serializeState(previousState) !== serializeState(finalState),
    tools,
  };
}

function hasWork(plan: Plan): boolean {
  return (
    plan.manifestChanged ||
    plan.stateChanged ||
    plan.tools.some(
      (tool) =>
        tool.conflicts.length > 0 ||
        tool.deletes.length > 0 ||
        tool.writes.length > 0 ||
        tool.emptyDirectories,
    )
  );
}

function assertNoConflicts(plan: Plan): void {
  const conflicts = plan.tools.flatMap(({ conflicts, runtime }) =>
    conflicts.map(({ key, rawPath, reason }) =>
      [
        `  ${displayCopyPath(runtime, key)} ${reason}`,
        `    raw file: ${displayRawPath(runtime, rawPath)}`,
      ].join("\n"),
    ),
  );

  const repoRoot = plan.tools[0]?.runtime.repoRoot;
  if (conflicts.length > 0) {
    throw new ReconcileConflictError(
      [
        `stopped without changing anything in ${repoRoot}`,
        "These files would overwrite, or clash with, a copy generated from .shared-configs:",
        ...conflicts,
        "To keep an edit, merge it into the raw file and then delete the file listed above it.",
        "To discard it, just delete the listed file. Then run chezmoi again.",
      ].join("\n"),
    );
  }
}

function executePlan(plan: Plan, sourceStateRoot: string, removeManifestPath: string): void {
  const stateDir = stateDirFor(sourceStateRoot);
  const writeState = (state: CopyState): void =>
    writeAtomically(sourceStateRoot, statePathFor(sourceStateRoot), serializeState(state));
  const pathFor = (key: string): string => path.join(sourceStateRoot, fromPosixPath(key));
  const assertUnchanged = (runtime: ReconcileRuntime, { before, key }: FileChange): void => {
    const current = readIfExists(pathFor(key));
    if (before === null ? current !== null : current === null || !current.equals(before)) {
      throw new ReconcileConflictError(
        `${displayCopyPath(runtime, key)} changed during this run. Run chezmoi again.`,
      );
    }
  };

  if (!fs.existsSync(path.join(stateDir, ".gitignore"))) {
    fs.writeFileSync(path.join(stateDir, ".gitignore"), "*\n");
  }

  // Record old and new hashes first. If this run is interrupted, the next one still recognizes
  // every copy as generated, whichever version it holds.
  const changes = plan.tools.flatMap(({ deletes, writes }) => [...deletes, ...writes]);
  if (changes.length > 0) {
    const pendingState: CopyState = new Map(plan.previousState);
    for (const [key, hashes] of plan.finalState) {
      pendingState.set(key, [...new Set([...(plan.previousState.get(key) ?? []), ...hashes])]);
    }
    writeState(pendingState);
  }

  for (const { deletes, emptyDirectories, runtime } of plan.tools) {
    for (const change of deletes) {
      assertUnchanged(runtime, change);
      runtime.logger.debug(`Removing generated file: ${displayCopyPath(runtime, change.key)}`);
      fs.rmSync(pathFor(change.key));
    }

    if (deletes.length > 0 || emptyDirectories) {
      for (const platform of runtime.platforms) {
        pruneEmptyDirectories(platform.wrapperRoot);
      }
    }
  }

  for (const { runtime, writes } of plan.tools) {
    for (const change of writes) {
      assertUnchanged(runtime, change);
      runtime.logger.debug(
        `Copying: ${displayRawPath(runtime, change.copy.rawPath)} -> ${displayCopyPath(runtime, change.key)}`,
      );
      writeAtomically(sourceStateRoot, pathFor(change.key), change.copy.data);
    }
  }

  // Forget removed copies only after the manifest lists them.
  if (plan.manifestChanged) {
    writeAtomically(sourceStateRoot, removeManifestPath, plan.manifest);
  }
  if (plan.stateChanged || changes.length > 0) {
    writeState(plan.finalState);
  }
}

function logPlan({ addedRawPaths, removedRawPaths, runtime, summary }: ToolPlan): void {
  const { logger } = runtime;

  logger.debug(`Configuration loaded: host=${runtime.hostKind} log_mode=${runtime.logMode}`);
  logger.debug(`Canonical raw root: ${runtime.rawRoot}`);
  logger.debug(`Unix copy root: ${runtime.platformConfigs.unix.wrapperRoot}`);
  logger.debug(`Windows copy root: ${runtime.platformConfigs.windows.wrapperRoot}`);
  logger.debug(`Host target root: ${runtime.hostPlatform.targetRoot}`);
  logger.debug(`Remove manifest: ${runtime.removeManifestPath}`);
  logger.verbose(`Scanned ${summary.raw} raw ${summary.toolName} file(s)`);
  for (const rawPath of addedRawPaths) {
    logger.verbose(`Added raw file: ${displayRawPath(runtime, rawPath)}`);
  }
  for (const rawPath of removedRawPaths) {
    logger.verbose(`Removed raw file: ${displayRawPath(runtime, rawPath)}`);
  }
  logger.info(
    [
      `tool=${summary.toolName}`,
      `raw=${summary.raw}`,
      `added=${summary.added}`,
      `removed=${summary.removed}`,
      `host=${summary.host}`,
      `target_root=${summary.targetRoot}`,
    ].join(" "),
  );
}

async function reconcile(
  toolList: ToolConfig[],
  options: ReconcileOptions,
): Promise<ReconcileSummary[]> {
  const { sourceStateRoot } = resolveBasePaths(options, defaultRepoRoot);
  const removeManifestPath =
    options.removeManifestPath ?? path.join(sourceStateRoot, ".chezmoiremove");
  const runtimes = toolList.map((tool) => createRuntime(tool, options));
  let plan = createPlan(runtimes, sourceStateRoot, removeManifestPath);

  if (hasWork(plan)) {
    // Another run may have been halfway through, so plan again once it has finished.
    plan = await withLock(sourceStateRoot, () => {
      const lockedPlan = createPlan(runtimes, sourceStateRoot, removeManifestPath);
      assertNoConflicts(lockedPlan);
      if (hasWork(lockedPlan)) {
        executePlan(lockedPlan, sourceStateRoot, removeManifestPath);
      }
      return lockedPlan;
    });
  }

  plan.tools.forEach(logPlan);
  return plan.tools.map(({ summary }) => summary);
}

export async function reconcileTool(
  tool: ToolConfig,
  options: ReconcileOptions = {},
): Promise<ReconcileSummary> {
  const [summary] = await reconcile([tool], options);
  return summary!;
}

export async function reconcileAllTools(
  options: ReconcileOptions = {},
  toolList: ToolConfig[] = defaultTools,
): Promise<ReconcileAllSummary> {
  validateToolRegistry(toolList);
  return { tools: await reconcile(toolList, options) };
}

function writeFallbackError(
  message: string,
  logPrefix: string,
  stderr: (line: string) => void,
  now: () => Date,
): void {
  stderr(`[${formatTimestamp(now())}] ERROR: ${logPrefix} ${message}\n`);
}

export async function runCli(options: RunCliOptions = {}): Promise<void> {
  const { exit = (code: number) => process.exit(code), ...reconcileOptions } = options;
  const logPrefix = "[reconcile-configs]";

  try {
    await reconcileAllTools(reconcileOptions);
  } catch (error: unknown) {
    const message =
      error instanceof ReconcileConflictError
        ? error.message
        : error instanceof Error
          ? error.stack ?? error.message
          : String(error);
    writeFallbackError(
      message,
      logPrefix,
      reconcileOptions.stderr ?? ((line) => process.stderr.write(line)),
      reconcileOptions.now ?? (() => new Date()),
    );
    exit(1);
  }
}

export async function main(): Promise<void> {
  await runCli();
}

if (import.meta.main) {
  await main();
}
