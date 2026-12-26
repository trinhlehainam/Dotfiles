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

/** The chezmoi command that started the hook. `args` is its command line, joined with spaces. */
export type ChezmoiCommand = { args: string; dir: string; name: string };

export type ReconcileOptions = {
  command?: ChezmoiCommand;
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

/** A file in a chezmoi source directory that belongs to a shared tool. */
type SourceFile = { kind: string; legacy: boolean; rawPath: string; sourcePath: string };

function sourceRootFor(sourceStateRoot: string, targetPrefix: string): string {
  return path.join(sourceStateRoot, targetPrefix.replace(/^\./, "dot_"));
}

/** Path of the target that chezmoi derives from a source path, relative to the same directory. */
function targetNameFor(sourceName: string): string {
  return sourceName
    .split("/")
    .map((name) =>
      name
        .replace(/^(?:(?:create|modify|symlink|encrypted|private|readonly|empty|executable|exact|literal)_)*/, "")
        .replace(/^dot_/, "."),
    )
    .join("/")
    .replace(/(?:\.literal|\.tmpl)+$/, "");
}

/** Finds include templates from earlier commits, for every platform, and ordinary source files. */
function findSourceFiles(tool: ToolConfig, sourceStateRoot: string): SourceFile[] {
  return Object.entries(tool.targets).flatMap(([kind, { targetPrefix }]) => {
    const root = sourceRootFor(sourceStateRoot, targetPrefix);

    return listFiles(root).flatMap((name) => {
      const sourcePath = path.join(root, name);
      const wrappedPath = name.replace(/\.tmpl$/, "");
      const include = JSON.stringify(path.posix.join(tool.source, wrappedPath));
      const content = readIfExists(sourcePath);
      if (content === null) {
        return []; // Another run just removed it.
      }

      const legacy = name !== wrappedPath && content === `{{- include ${include} -}}`;
      return [{ kind, legacy, rawPath: legacy ? wrappedPath : targetNameFor(name), sourcePath }];
    });
  });
}

/** An expected stop, reported without a stack trace. */
class StopError extends Error {}

/**
 * chezmoi would open a wrong path for a shared file, or add a second source for it, and then reject
 * the source state. Stop these commands first, and name the raw file.
 */
function assertCommandIsSafe(runtime: ReconcileRuntime, targets: string[], command: ChezmoiCommand): void {
  const { hostHome, rawRoot, targetPrefix } = runtime;
  // chezmoi does not quote the arguments, so a path with spaces may span several words.
  const words = command.args.split(" ");
  const args = words.flatMap((_, start) =>
    words.slice(start).map((_, length) => words.slice(start, start + length + 1).join(" ")),
  );
  const paths =
    command.name === "merge-all"
      ? targets.filter((target) => {
          const deployed = readIfExists(path.join(hostHome, target));
          return deployed !== null && deployed !== readIfExists(path.join(rawRoot, target.slice(targetPrefix.length)));
        })
      : ["add", "edit", "merge"].includes(command.name)
        ? args
            .map((arg) => toPosixPath(path.relative(hostHome, path.resolve(command.dir, arg))))
            .filter((arg) => targets.some((target) => target === arg || target.startsWith(`${arg}/`)))
        : [];

  for (const target of paths) {
    const inTool = target === targetPrefix || target.startsWith(`${targetPrefix}/`);
    if (inTool || command.name !== "edit") {
      const rawPath = path.join(rawRoot, inTool ? target.slice(targetPrefix.length) : "");
      throw new StopError(
        [
          `\`chezmoi ${command.name}\` does not work on shared files. Nothing was changed.`,
          `  requested: ${path.join(hostHome, target)}`,
          `  edit this instead: ${rawPath}`,
          ...(command.name === "add" ? ["To add other files, name each one instead of its directory."] : []),
        ].join("\n"),
      );
    }
  }
}

/** Files that make chezmoi reject the source state. They may hold the user's text, so keep them. */
function assertNoLeftovers(runtime: ReconcileRuntime, sourceFiles: SourceFile[], rawPaths: string[]): void {
  const leftovers = sourceFiles
    .filter(({ kind, legacy }) => kind === runtime.hostKind && !legacy)
    .flatMap(({ rawPath, sourcePath }) => {
      const stray = path.basename(sourcePath) === "create_empty_";
      return stray || rawPaths.includes(rawPath)
        ? [{ rawPath: path.join(runtime.rawRoot, stray ? path.dirname(rawPath) : rawPath), sourcePath }]
        : [];
    });

  if (leftovers.length > 0) {
    const shown = leftovers.slice(0, 5);
    throw new StopError(
      [
        `${leftovers.length} file(s) in the chezmoi source clash with shared files. Nothing was changed.`,
        ...shown.flatMap(({ rawPath, sourcePath }) => [
          `  shared: ${rawPath}`,
          `  delete after moving any changes you want to the shared file: rm "${sourcePath}"`,
        ]),
        ...(leftovers.length > shown.length ? [`  and ${leftovers.length - shown.length} more`] : []),
      ].join("\n"),
    );
  }
}

function removeLegacyWrapper({ sourcePath }: SourceFile): void {
  try {
    rmSync(sourcePath, { force: true });
  } catch (error) {
    // Windows reports an error when another run deletes the same file at the same moment.
    if (existsSync(sourcePath)) {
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

function overlaps(left: string, right: string): boolean {
  return left === right || left.startsWith(`${right}/`) || right.startsWith(`${left}/`);
}

export async function reconcileAllTools(
  options: ReconcileOptions = {},
  toolList: ToolConfig[] = defaultTools,
): Promise<ReconcileAllSummary> {
  validateToolRegistry(toolList);

  const command = options.command ?? {
    args: process.env.CHEZMOI_ARGS ?? "",
    dir: process.env.CHEZMOI_COMMAND_DIR ?? process.cwd(),
    name: process.env.CHEZMOI_COMMAND ?? "",
  };
  const sourceStateRoot = path.resolve(resolveBasePaths(options, defaultRepoRoot).sourceStateRoot);
  const externalsPath = path.join(sourceStateRoot, ".shared-configs.json");
  const removeManifestPath = path.join(sourceStateRoot, ".chezmoiremove");

  // Another run writes the manifest, then the list, then deletes wrappers. Reading in the opposite
  // order means that a file missing from an earlier step is always covered by the next one.
  const sourceFiles = toolList.map((tool) => findSourceFiles(tool, sourceStateRoot));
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
    assertCommandIsSafe(runtime, rawPaths.map((rawPath) => prefix + rawPath), command);
    assertNoLeftovers(runtime, sourceFiles[index]!, rawPaths);
    const moved = new Set(
      sourceFiles[index]!
        .filter(({ kind, legacy }) => !legacy && kind === runtime.hostKind)
        .map(({ rawPath }) => prefix + rawPath),
    );
    const previous = new Set([
      ...previousTargets
        .filter((target) => target.startsWith(prefix))
        .map((target) => target.slice(prefix.length)),
      ...sourceFiles[index]!
        .filter(({ kind, legacy }) => legacy && kind === runtime.hostKind)
        .map(({ rawPath }) => rawPath),
    ]);
    const added = rawPaths.filter((rawPath) => !previous.has(rawPath));
    const removed = [...previous].filter((rawPath) => !rawPaths.includes(rawPath)).sort();

    candidates.push(
      ...[
        ...removed.map((rawPath) => prefix + rawPath),
        ...previousRemoveEntries.filter(
          (entry) => entry.startsWith(prefix) && existsSync(path.join(hostHome, entry)),
        ),
      ].filter((entry) => !moved.has(entry)),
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
  const removeEntries = [...new Set(candidates)]
    .filter((entry) => !targets.some((target) => overlaps(entry, target)))
    .sort();

  writeFileIfChanged(removeManifestPath, removeEntries.map((entry) => `${entry}\n`).join(""));
  writeFileIfChanged(externalsPath, `${JSON.stringify(externals, null, 1)}\n`);
  sourceFiles.flat().filter(({ legacy }) => legacy).forEach(removeLegacyWrapper);
  for (const { targets: platforms } of toolList) {
    for (const { targetPrefix } of Object.values(platforms)) {
      pruneEmptyDirectories(sourceRootFor(sourceStateRoot, targetPrefix));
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
    const message =
      error instanceof StopError
        ? error.message
        : error instanceof Error ? error.stack ?? error.message : String(error);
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
