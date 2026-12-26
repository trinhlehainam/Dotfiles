import {
  existsSync, readdirSync, readFileSync, renameSync, rmdirSync, rmSync, writeFileSync, type Dirent,
} from "node:fs";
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

/** Entries of a chezmoi `.chezmoiexternal` file, keyed by target path. */
type Externals = Record<string, { type: "file"; url: string }>;

type ReconcileRuntime = {
  hostHome: string;
  hostKind: PlatformKind;
  logger: Logger;
  logMode: LogMode;
  rawRoot: string;
  repoRoot: string;
  targetPrefix: string;
  tool: ToolConfig;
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

function createRuntime(
  tool: ToolConfig,
  options: ReconcileOptions,
  sourceStateRoot: string,
): ReconcileRuntime {
  const hostKind = options.hostKind ?? defaultHostKind;
  const target = tool.targets[hostKind];
  const logMode = options.logMode ?? resolveLogMode(process.env.CHEZMOI_ARGS ?? "");

  if (target === undefined) {
    throw new Error(`unsupported host platform: ${hostKind}`);
  }

  return {
    hostHome: options.hostHome ?? os.homedir(),
    hostKind,
    logger: createLogger(`[reconcile-configs/${tool.name}]`, logMode, {
      stdout: options.stdout ?? ((line) => process.stdout.write(line)),
      stderr: options.stderr ?? ((line) => process.stderr.write(line)),
      now: options.now ?? (() => new Date()),
    }),
    logMode,
    rawRoot: path.join(sourceStateRoot, tool.source),
    repoRoot: resolveBasePaths(options, defaultRepoRoot).repoRoot,
    targetPrefix: target.targetPrefix,
    tool,
  };
}

function toPosixPath(value: string): string {
  return value.split(path.sep).join(path.posix.sep);
}

function displayRawPath(runtime: ReconcileRuntime, relativePath: string): string {
  return toPosixPath(path.relative(runtime.repoRoot, path.join(runtime.rawRoot, relativePath)));
}

/**
 * URL of a file that chezmoi reads from disk. chezmoi uses the URL path as the file name, so
 * `file:///C:/x` would open `/C:/x`. The `//./` device prefix keeps the drive letter valid.
 */
export function fileUrl(absolutePath: string): string {
  const posixPath = absolutePath.replaceAll("\\", "/").replace(/^(?=[A-Za-z]:\/)/, "//./");
  return `file://${posixPath.split("/").map(encodeURIComponent).join("/").replace(/%3A/g, ":")}`;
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
function writeFileIfChanged(targetPath: string, content: string): boolean {
  if (readIfExists(targetPath) === content) {
    return false;
  }

  const temporaryPath = `${targetPath}.${process.pid}.tmp`;
  writeFileSync(temporaryPath, content);
  try {
    renameSync(temporaryPath, targetPath);
  } catch {
    // Windows refuses to replace a file that another process holds open.
    writeFileSync(targetPath, content);
    rmSync(temporaryPath, { force: true });
  }
  return true;
}

function readPreviousTargets(externalsPath: string): string[] {
  try {
    return Object.keys(JSON.parse(readIfExists(externalsPath) ?? "{}") as Externals);
  } catch {
    return [];
  }
}

type LegacyWrapper = { kind: string; rawPath: string; wrapperPath: string };

function legacyRootFor(sourceStateRoot: string, targetPrefix: string): string {
  return path.join(sourceStateRoot, targetPrefix.replace(/^\./, "dot_"));
}

/** Finds the include templates that earlier commits generated for every platform. */
function findLegacyWrappers(tool: ToolConfig, sourceStateRoot: string): LegacyWrapper[] {
  return Object.entries(tool.targets).flatMap(([kind, { targetPrefix }]) => {
    const root = legacyRootFor(sourceStateRoot, targetPrefix);

    return listFiles(root)
      .map((name) => ({
        kind,
        rawPath: name.replace(/\.tmpl$/, ""),
        wrapperPath: path.join(root, name),
      }))
      .filter(({ rawPath, wrapperPath }) => {
        const include = JSON.stringify(path.posix.join(tool.source, rawPath));
        return (
          wrapperPath.endsWith(".tmpl") &&
          readIfExists(wrapperPath) === `{{- include ${include} -}}`
        );
      });
  });
}

function removeLegacyWrapper({ wrapperPath }: LegacyWrapper): void {
  try {
    rmSync(wrapperPath, { force: true });
  } catch (error) {
    // Windows reports an error when another run deletes the same file at the same moment.
    if (existsSync(wrapperPath)) {
      throw error;
    }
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

/** Whether an ordinary chezmoi source file, other than an earlier wrapper, provides `target`. */
function hasOrdinarySource(root: string, target: string, legacyPaths: Set<string>): boolean {
  const dir = path.join(root, path.posix.dirname(target).replace(/^\./, "dot_"));
  return listFiles(dir).some(
    (name) =>
      !legacyPaths.has(path.join(dir, name)) &&
      name
        .replace(/^(?:(?:create|modify|symlink|encrypted|private|readonly|empty|executable|literal)_)*/, "")
        .replace(/(?:\.literal|\.tmpl)+$/, "") === path.posix.basename(target),
  );
}

function overlaps(left: string, right: string): boolean {
  return left === right || left.startsWith(`${right}/`) || right.startsWith(`${left}/`);
}

export async function reconcileAllTools(
  options: ReconcileOptions = {},
  toolList: ToolConfig[] = defaultTools,
): Promise<ReconcileAllSummary> {
  validateToolRegistry(toolList);

  const sourceStateRoot = path.resolve(resolveBasePaths(options, defaultRepoRoot).sourceStateRoot);
  const externalsPath = path.join(sourceStateRoot, ".shared-configs.json");
  const removeManifestPath = path.join(sourceStateRoot, ".chezmoiremove");

  // Another run writes the manifest, then the list, then deletes wrappers. Reading in the opposite
  // order means that a file missing from an earlier step is always covered by the next one.
  const legacyWrappers = toolList.map((tool) => findLegacyWrappers(tool, sourceStateRoot));
  const previousTargets = readPreviousTargets(externalsPath);
  const previousRemoveEntries = (readIfExists(removeManifestPath) ?? "").split(/\r?\n/);
  const externals: Externals = {};
  const candidates: string[] = [];

  const summaries = toolList.map((tool, index): ReconcileSummary => {
    const runtime = createRuntime(tool, options, sourceStateRoot);
    const { hostHome, logger, rawRoot, targetPrefix } = runtime;

    if (!existsSync(rawRoot)) {
      throw new Error(`canonical raw tree not found for tool "${tool.name}": ${rawRoot}`);
    }

    const rawPaths = listFiles(rawRoot);
    for (const rawPath of rawPaths) {
      externals[`${targetPrefix}/${rawPath}`] = {
        type: "file",
        url: fileUrl(path.join(rawRoot, rawPath)),
      };
    }

    const prefix = `${targetPrefix}/`;
    const previous = new Set([
      ...previousTargets
        .filter((target) => target.startsWith(prefix))
        .map((target) => target.slice(prefix.length)),
      ...legacyWrappers[index]!
        .filter(({ kind }) => kind === runtime.hostKind)
        .map(({ rawPath }) => rawPath),
    ]);
    const added = rawPaths.filter((rawPath) => !previous.has(rawPath));
    const removed = [...previous].filter((rawPath) => !rawPaths.includes(rawPath)).sort();

    candidates.push(
      ...removed.map((rawPath) => prefix + rawPath),
      ...previousRemoveEntries.filter(
        (entry) => entry.startsWith(prefix) && existsSync(path.join(hostHome, entry)),
      ),
    );

    const summary: ReconcileSummary = {
      raw: rawPaths.length,
      added: added.length,
      removed: removed.length,
      host: runtime.hostKind,
      targetRoot: path.join(hostHome, targetPrefix),
      toolName: tool.name,
    };

    logger.debug(`Configuration loaded: host=${summary.host} log_mode=${runtime.logMode}`);
    logger.debug(`Canonical raw root: ${rawRoot}`);
    logger.debug(`Host target root: ${summary.targetRoot}`);
    logger.verbose(`Scanned ${summary.raw} raw ${tool.name} file(s)`);
    for (const rawPath of added) {
      logger.verbose(`Added raw file: ${displayRawPath(runtime, rawPath)}`);
    }
    for (const rawPath of removed) {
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

    return summary;
  });

  // chezmoi rejects removing a path that is also a target, or a parent or child of one.
  const targets = Object.keys(externals);
  const legacyPaths = new Set(legacyWrappers.flat().map(({ wrapperPath }) => wrapperPath));
  const removeEntries = [...new Set(candidates)]
    .filter(
      (entry) =>
        !targets.some((target) => overlaps(entry, target)) &&
        !hasOrdinarySource(sourceStateRoot, entry, legacyPaths),
    )
    .sort();

  writeFileIfChanged(removeManifestPath, removeEntries.map((entry) => `${entry}\n`).join(""));
  writeFileIfChanged(externalsPath, `${JSON.stringify(externals, null, 1)}\n`);
  legacyWrappers.flat().forEach(removeLegacyWrapper);
  for (const { targets: platforms } of toolList) {
    for (const { targetPrefix } of Object.values(platforms)) {
      pruneEmptyDirectories(legacyRootFor(sourceStateRoot, targetPrefix));
    }
  }

  return { tools: summaries };
}

export async function reconcileTool(
  tool: ToolConfig,
  options: ReconcileOptions = {},
): Promise<ReconcileSummary> {
  return (await reconcileAllTools(options, [tool])).tools[0]!;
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
    const message = error instanceof Error ? error.stack ?? error.message : String(error);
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
