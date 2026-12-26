import { afterEach, describe, expect, test } from "bun:test";
import { promises as fs } from "node:fs";
import os from "node:os";
import path from "node:path";

import {
  fileUrl,
  reconcileAllTools,
  reconcileTool,
  resolveBasePaths,
  resolveLogMode,
  resolvePathOverrides,
  runCli,
  tokenizeShellWords,
  type LogMode,
  type PlatformKind,
  type ReconcileOptions,
} from "./reconcile-configs.ts";
import { type ToolConfig, validateToolRegistry } from "./tools.config.ts";

type TestWorkspace = {
  hostHome: string;
  rawRoot: string;
  removeManifestPath: string;
  repoRoot: string;
  sourceStateRoot: string;
  stderr: string[];
  stdout: string[];
};

const nvimTool: ToolConfig = {
  name: "nvim",
  source: ".shared-configs/nvim",
  targets: {
    unix: {
      targetPrefix: ".config/nvim",
    },
    windows: {
      targetPrefix: "AppData/Local/nvim",
    },
  },
};

const tempDirs: string[] = [];

afterEach(async () => {
  await Promise.all(
    tempDirs.map((targetPath) => fs.rm(targetPath, { recursive: true, force: true })),
  );
  tempDirs.length = 0;
});

async function createWorkspace(tool: ToolConfig = nvimTool): Promise<TestWorkspace> {
  const repoRoot = await fs.mkdtemp(path.join(os.tmpdir(), "reconcile-configs-test-"));
  tempDirs.push(repoRoot);

  const sourceStateRoot = path.join(repoRoot, "home");
  const rawRoot = path.join(sourceStateRoot, ...tool.source.split("/"));
  const hostHome = path.join(repoRoot, "host-home");

  await fs.mkdir(rawRoot, { recursive: true });
  await fs.mkdir(hostHome, { recursive: true });

  return {
    hostHome,
    rawRoot,
    removeManifestPath: path.join(sourceStateRoot, ".chezmoiremove"),
    repoRoot,
    sourceStateRoot,
    stderr: [],
    stdout: [],
  };
}

function makeRunOptions(
  workspace: TestWorkspace,
  overrides: Partial<{
    hostKind: PlatformKind;
    logMode: LogMode;
  }> = {},
): ReconcileOptions {
  workspace.stdout.length = 0;
  workspace.stderr.length = 0;

  return {
    hostHome: workspace.hostHome,
    hostKind: overrides.hostKind ?? "unix",
    logMode: overrides.logMode ?? "info",
    repoRoot: workspace.repoRoot,
    stderr: (line: string) => workspace.stderr.push(line),
    stdout: (line: string) => workspace.stdout.push(line),
  };
}

async function writeFile(targetPath: string, content: string): Promise<void> {
  await fs.mkdir(path.dirname(targetPath), { recursive: true });
  await fs.writeFile(targetPath, content, "utf8");
}

async function readFile(targetPath: string): Promise<string> {
  return fs.readFile(targetPath, "utf8");
}

async function exists(targetPath: string): Promise<boolean> {
  try {
    await fs.access(targetPath);
    return true;
  } catch {
    return false;
  }
}

async function sleep(milliseconds: number): Promise<void> {
  await new Promise((resolve) => setTimeout(resolve, milliseconds));
}

describe("log mode helpers", () => {
  const logModeCases: Array<[string, LogMode]> = [
    ["", "info"],
    ["chezmoi apply -v", "verbose"],
    ["chezmoi apply --verbose", "verbose"],
    ["chezmoi apply -v --debug", "debug"],
  ];

  test("tokenizes quoted shell words from CHEZMOI_ARGS", () => {
    expect(
      tokenizeShellWords(`chezmoi apply --config "/tmp/chez moi.toml" --debug`),
    ).toEqual([
      "chezmoi",
      "apply",
      "--config",
      "/tmp/chez moi.toml",
      "--debug",
    ]);
  });

  test("tokenizes single-quoted values and ignores repeated spaces", () => {
    expect(
      tokenizeShellWords(`  chezmoi   apply   --config   '/tmp/chez moi.toml'   -v  `),
    ).toEqual([
      "chezmoi",
      "apply",
      "--config",
      "/tmp/chez moi.toml",
      "-v",
    ]);
  });

  test("keeps quoted flag values intact when the quote starts after =", () => {
    expect(
      tokenizeShellWords(`chezmoi apply --source="/tmp/my -v repo" --debug`),
    ).toEqual([
      "chezmoi",
      "apply",
      "--source=/tmp/my -v repo",
      "--debug",
    ]);
  });

  test.each(logModeCases)("resolves %p to %p", (rawArgs, expectedMode) => {
    expect(resolveLogMode(rawArgs)).toBe(expectedMode);
  });

  test("does not treat -v inside a quoted flag value as verbose mode", () => {
    expect(resolveLogMode(`chezmoi apply --source="/tmp/my -v repo"`)).toBe("info");
  });

  test("does not treat --debug inside a quoted flag value as debug mode", () => {
    expect(resolveLogMode(`chezmoi apply --source="/tmp/my --debug repo"`)).toBe(
      "info",
    );
  });
});

describe("resolvePathOverrides", () => {
  test("returns empty overrides when no path flags are present", () => {
    expect(resolvePathOverrides("chezmoi apply -v")).toEqual({
      sourceDir: undefined,
      workingTree: undefined,
    });
  });

  test("resolves --source to sourceDir", () => {
    expect(resolvePathOverrides("chezmoi apply --source /tmp/worktree/home")).toEqual({
      sourceDir: "/tmp/worktree/home",
      workingTree: undefined,
    });
  });

  test("resolves -S short flag to sourceDir", () => {
    expect(resolvePathOverrides("chezmoi apply -S /tmp/worktree/home")).toEqual({
      sourceDir: "/tmp/worktree/home",
      workingTree: undefined,
    });
  });

  test("resolves --working-tree to workingTree", () => {
    expect(resolvePathOverrides("chezmoi apply --working-tree /tmp/worktree")).toEqual({
      sourceDir: undefined,
      workingTree: "/tmp/worktree",
    });
  });

  test("resolves -W short flag to workingTree", () => {
    expect(resolvePathOverrides("chezmoi apply -W /tmp/worktree")).toEqual({
      sourceDir: undefined,
      workingTree: "/tmp/worktree",
    });
  });

  test("resolves both flags together", () => {
    expect(
      resolvePathOverrides(
        "chezmoi apply -S /tmp/worktree/home -W /tmp/worktree",
      ),
    ).toEqual({
      sourceDir: "/tmp/worktree/home",
      workingTree: "/tmp/worktree",
    });
  });

  test("resolves long flags together with extra flags", () => {
    expect(
      resolvePathOverrides(
        "chezmoi diff --init --source /wt/home --working-tree /wt -v",
      ),
    ).toEqual({
      sourceDir: "/wt/home",
      workingTree: "/wt",
    });
  });

  test("handles quoted paths with spaces", () => {
    expect(
      resolvePathOverrides(
        `chezmoi apply -S "/tmp/my worktree/home" -W "/tmp/my worktree"`,
      ),
    ).toEqual({
      sourceDir: "/tmp/my worktree/home",
      workingTree: "/tmp/my worktree",
    });
  });

  test("preserves backslashes in quoted Windows paths", () => {
    expect(
      resolvePathOverrides(
        String.raw`chezmoi apply -S "C:\Users\me\repo\home" -W "C:\Users\me\repo"`,
      ),
    ).toEqual({
      sourceDir: String.raw`C:\Users\me\repo\home`,
      workingTree: String.raw`C:\Users\me\repo`,
    });
  });

  test("preserves quoted empty values", () => {
    expect(tokenizeShellWords(`chezmoi apply --source "" -W /tmp/worktree`)).toEqual([
      "chezmoi",
      "apply",
      "--source",
      "",
      "-W",
      "/tmp/worktree",
    ]);
  });

  test("keeps empty quoted source override from consuming next flag", () => {
    expect(resolvePathOverrides(`chezmoi apply --source "" -W /tmp/worktree`)).toEqual({
      sourceDir: "",
      workingTree: "/tmp/worktree",
    });
  });

  test("returns empty overrides for empty args", () => {
    expect(resolvePathOverrides("")).toEqual({
      sourceDir: undefined,
      workingTree: undefined,
    });
  });
});

describe("resolveBasePaths", () => {
  test("falls back to .chezmoiroot when no overrides are present", async () => {
    const repoRoot = await fs.mkdtemp(path.join(os.tmpdir(), "chezmoi-paths-test-"));
    tempDirs.push(repoRoot);
    await fs.writeFile(path.join(repoRoot, ".chezmoiroot"), "dotfiles\n", "utf8");

    expect(resolveBasePaths({}, repoRoot, "")).toEqual({
      repoRoot,
      sourceStateRoot: path.join(repoRoot, "dotfiles"),
    });
  });
});

/** The include template that earlier commits generated for one raw file, on both platforms. */
async function seedLegacyWrappers(workspace: TestWorkspace, ...rawPaths: string[]): Promise<void> {
  for (const rawPath of rawPaths) {
    for (const root of ["dot_config/nvim", "AppData/Local/nvim"]) {
      await writeFile(
        path.join(workspace.sourceStateRoot, root, `${rawPath}.tmpl`),
        `{{- include ".shared-configs/nvim/${rawPath}" -}}`,
      );
    }
  }
}

async function readTargets(workspace: TestWorkspace): Promise<string[]> {
  return Object.keys(
    JSON.parse(await readFile(path.join(workspace.sourceStateRoot, ".shared-configs.json"))),
  );
}

/** Every path under `rootDir` with its modification time, to prove that a run wrote nothing. */
async function snapshot(rootDir: string): Promise<Record<string, number>> {
  const entries = await fs.readdir(rootDir, { recursive: true });
  return Object.fromEntries(
    await Promise.all(
      [".", ...entries.sort()].map(async (entry) => [
        entry,
        (await fs.lstat(path.join(rootDir, entry))).mtimeMs,
      ]),
    ),
  );
}

describe("reconcileTool (nvim)", () => {
  const raw = (workspace: TestWorkspace, name: string) => path.join(workspace.rawRoot, name);
  const run = (workspace: TestWorkspace) => reconcileTool(nvimTool, makeRunOptions(workspace));

  test("lists visible raw files and ignores dotfile basenames", async () => {
    const workspace = await createWorkspace();
    for (const name of ["init.lua", "lua/core/options.lua", ".ignored.lua", ".private/visible.lua"]) {
      await writeFile(raw(workspace, name), "x\n");
    }

    expect(await reconcileTool(nvimTool, makeRunOptions(workspace, { logMode: "verbose" }))).toEqual({
      raw: 3, added: 3, removed: 0, host: "unix",
      targetRoot: path.join(workspace.hostHome, ".config", "nvim"), toolName: "nvim",
    });
    expect(await readTargets(workspace)).toEqual([
      ".config/nvim/.private/visible.lua", ".config/nvim/init.lua", ".config/nvim/lua/core/options.lua",
    ]);
    const stdout = workspace.stdout.join("");
    expect(stdout).toContain("VERBOSE: [reconcile-configs/nvim] Scanned 3 raw nvim file(s)");
    expect(stdout).toContain("Added raw file: home/.shared-configs/nvim/lua/core/options.lua");
    expect(stdout).toContain("INFO: [reconcile-configs/nvim] tool=nvim raw=3 added=3 removed=0 host=unix");
    expect(workspace.stderr).toHaveLength(0);
  });

  test("lists only the host platform's targets", async () => {
    const workspace = await createWorkspace();
    await writeFile(raw(workspace, "init.lua"), "x\n");
    await reconcileTool(nvimTool, makeRunOptions(workspace, { hostKind: "windows" }));
    expect(await readTargets(workspace)).toEqual(["AppData/Local/nvim/init.lua"]);
  });

  test("a run with nothing to do writes nothing, also after a raw edit", async () => {
    const workspace = await createWorkspace();
    await writeFile(raw(workspace, "init.lua"), "1\n");
    await run(workspace);
    await writeFile(raw(workspace, "init.lua"), "2\n");
    const before = await snapshot(workspace.sourceStateRoot);
    await sleep(25);
    expect(await run(workspace)).toMatchObject({ added: 0, removed: 0 });
    expect(await snapshot(workspace.sourceStateRoot)).toEqual(before);
  });

  test("schedules removals until the target is gone, for this host only", async () => {
    const workspace = await createWorkspace();
    await writeFile(raw(workspace, "init.lua"), "x\n");
    await writeFile(raw(workspace, "old.lua"), "x\n");
    await run(workspace);
    await writeFile(
      workspace.removeManifestPath,
      ".config/nvim/keep.lua\n.config/nvim/gone.lua\nAppData/Local/nvim/other.lua\n",
    );
    const deployed = path.join(workspace.hostHome, ".config/nvim");
    await writeFile(path.join(deployed, "keep.lua"), "x\n");
    await writeFile(path.join(deployed, "old.lua"), "x\n");
    await fs.rm(raw(workspace, "old.lua"));

    expect(await run(workspace)).toMatchObject({ added: 0, removed: 1 });
    const manifest = ".config/nvim/keep.lua\n.config/nvim/old.lua\n";
    expect(await readFile(workspace.removeManifestPath)).toBe(manifest);
    expect(await run(workspace)).toMatchObject({ removed: 0 });
    expect(await readFile(workspace.removeManifestPath)).toBe(manifest);

    await fs.rm(deployed, { recursive: true });
    await run(workspace);
    expect(await readFile(workspace.removeManifestPath)).toBe("");
  });

  test("never removes a path that contains, or lies inside, a target", async () => {
    const workspace = await createWorkspace();
    await writeFile(raw(workspace, "a"), "file\n");
    await writeFile(raw(workspace, "b/c"), "in a directory\n");
    await run(workspace);
    await fs.rm(raw(workspace, "a"));
    await fs.rm(raw(workspace, "b"), { recursive: true });
    await writeFile(raw(workspace, "a/x"), "in a directory\n");
    await writeFile(raw(workspace, "b"), "file\n");
    await run(workspace);
    expect(await readFile(workspace.removeManifestPath)).toBe("");
  });

  test("does not remove the target of a file that moved to an ordinary source", async () => {
    const workspace = await createWorkspace();
    for (const name of ["lua/run.sh", "lua/plain.lua", "lua/gone.lua"]) {
      await writeFile(raw(workspace, name), "x\n");
    }
    await run(workspace);
    await fs.rm(raw(workspace, "lua"), { recursive: true });
    const ordinary = path.join(workspace.sourceStateRoot, "dot_config/nvim/lua");
    await writeFile(path.join(ordinary, "private_executable_run.sh.tmpl"), "x\n");
    await writeFile(path.join(ordinary, "plain.lua"), "x\n");
    await writeFile(path.join(ordinary, "not_gone.lua"), "x\n");
    await run(workspace);
    expect(await readFile(workspace.removeManifestPath)).toBe(".config/nvim/lua/gone.lua\n");
  });

  test("replaces earlier include wrappers and keeps every other file beside them", async () => {
    const workspace = await createWorkspace();
    await writeFile(raw(workspace, "init.lua"), "x\n");
    await seedLegacyWrappers(workspace, "init.lua", "plugin/old.lua", "lua/a.lua");
    const wrapperRoot = path.join(workspace.sourceStateRoot, "dot_config/nvim");
    await writeFile(path.join(wrapperRoot, "lua/mine.lua"), "mine\n");
    await writeFile(path.join(wrapperRoot, "lua/edited.lua.tmpl"), "edited\n");

    expect(await run(workspace)).toMatchObject({ added: 0, raw: 1, removed: 2 });
    expect(await readFile(workspace.removeManifestPath)).toBe(
      ".config/nvim/lua/a.lua\n.config/nvim/plugin/old.lua\n",
    );
    expect((await fs.readdir(wrapperRoot, { recursive: true })).sort()).toEqual([
      "lua", path.join("lua", "edited.lua.tmpl"), path.join("lua", "mine.lua"),
    ]);
    expect(await exists(path.join(workspace.sourceStateRoot, "AppData/Local/nvim"))).toBe(false);
  });

  test("removes empty directories that an interrupted migration left behind", async () => {
    const workspace = await createWorkspace();
    const root = path.join(workspace.sourceStateRoot, "dot_config/nvim");
    await fs.mkdir(path.join(root, "lua/core"), { recursive: true });
    await run(workspace);
    expect(await exists(root)).toBe(false);
  });

  test("recovers from an unreadable list", async () => {
    const workspace = await createWorkspace();
    await writeFile(raw(workspace, "init.lua"), "x\n");
    await writeFile(path.join(workspace.sourceStateRoot, ".shared-configs.json"), "{ truncated");
    await run(workspace);
    expect(await readTargets(workspace)).toEqual([".config/nvim/init.lua"]);
  });

  test("concurrent and killed runs migrate without errors or lost removals", async () => {
    const workspace = await createWorkspace();
    const script = path.join(workspace.repoRoot, "run.ts");
    const { hostHome, repoRoot } = workspace;
    await writeFile(
      script,
      `import { reconcileTool } from ${JSON.stringify(path.join(import.meta.dir, "reconcile-configs.ts"))};
       await reconcileTool(${JSON.stringify(nvimTool)}, ${JSON.stringify({ hostHome, hostKind: "unix", logMode: "info", repoRoot })});`,
    );
    const spawn = () => Bun.spawn([process.execPath, "run", script], { stdout: "ignore", stderr: "pipe" });
    const names = Array.from({ length: 150 }, (_, index) => `d${index % 7}/${index}.lua`);
    const [removed, ...kept] = names;
    await writeFile(path.join(hostHome, ".config/nvim", removed!), "deployed\n");
    for (const name of kept) await writeFile(raw(workspace, name), "x\n");

    for (let round = 0; round < 6; round += 1) {
      await fs.rm(path.join(workspace.sourceStateRoot, ".shared-configs.json"), { force: true });
      await fs.rm(workspace.removeManifestPath, { force: true });
      await seedLegacyWrappers(workspace, ...names);
      const victim = spawn();
      await sleep(20 + round * 8);
      victim.kill("SIGKILL");
      const runs = [spawn(), spawn(), spawn()];
      const errors = await Promise.all(runs.map((child) => new Response(child.stderr).text()));
      expect(errors).toEqual(["", "", ""]);
      expect(await Promise.all(runs.map((child) => child.exited))).toEqual([0, 0, 0]);
      expect(await readTargets(workspace)).toHaveLength(kept.length);
      expect(await readFile(workspace.removeManifestPath)).toBe(`.config/nvim/${removed}\n`);
      expect(await exists(path.join(workspace.sourceStateRoot, "dot_config/nvim"))).toBe(false);
    }
  }, 30_000);

  test("fails before writing when the canonical raw root is missing", async () => {
    const workspace = await createWorkspace();
    await seedLegacyWrappers(workspace, "init.lua");
    await fs.rm(workspace.rawRoot, { recursive: true });
    const before = await snapshot(workspace.sourceStateRoot);
    await expect(run(workspace)).rejects.toThrow(
      `canonical raw tree not found for tool "nvim": ${workspace.rawRoot}`,
    );
    expect(await snapshot(workspace.sourceStateRoot)).toEqual(before);
  });

  test("runCli writes fallback stderr output and exits non-zero on startup errors", async () => {
    const workspace = await createWorkspace();
    const stderr: string[] = [];
    const exitCodes: number[] = [];
    await runCli({
      hostKind: "invalid" as PlatformKind,
      now: () => new Date(2026, 3, 5, 12, 34, 56),
      repoRoot: workspace.repoRoot,
      stderr: (line: string) => stderr.push(line),
      exit: (code: number) => { exitCodes.push(code); },
    });
    expect(exitCodes).toEqual([1]);
    expect(stderr).toHaveLength(1);
    expect(stderr[0]).toContain("[2026-04-05 12:34:56] ERROR: [reconcile-configs]");
    expect(stderr[0]).toContain("unsupported host platform: invalid");
  });
});

test("reconcileAllTools combines the targets and removals of every tool", async () => {
  const workspace = await createWorkspace();
  const extraTool: ToolConfig = {
    name: "extra",
    source: ".shared-configs/extra",
    targets: { unix: { targetPrefix: ".config/extra" }, windows: { targetPrefix: "AppData/Local/extra" } },
  };
  await writeFile(path.join(workspace.rawRoot, "init.lua"), "x\n");
  await writeFile(path.join(workspace.sourceStateRoot, ".shared-configs/extra/a.toml"), "x\n");
  await writeFile(workspace.removeManifestPath, ".config/nvim/stale.lua\n.config/extra/old.toml\n");
  await writeFile(path.join(workspace.hostHome, ".config/nvim/stale.lua"), "x\n");
  await writeFile(path.join(workspace.hostHome, ".config/extra/old.toml"), "x\n");

  const result = await reconcileAllTools(makeRunOptions(workspace), [nvimTool, extraTool]);
  expect(result.tools.map(({ raw, toolName }) => [toolName, raw])).toEqual([["nvim", 1], ["extra", 1]]);
  expect(await readTargets(workspace)).toEqual([".config/nvim/init.lua", ".config/extra/a.toml"]);
  expect(await readFile(workspace.removeManifestPath)).toBe(
    ".config/extra/old.toml\n.config/nvim/stale.lua\n",
  );
});

test.each([
  ["/home/me/a b/#1%é?.lua", "file:///home/me/a%20b/%231%25%C3%A9%3F.lua"],
  [String.raw`C:\Users\me\init.lua`, "file:////./C:/Users/me/init.lua"],
  [String.raw`\\server\share\init.lua`, "file:////server/share/init.lua"],
])("fileUrl(%p) is %p", (input, expected) => {
  expect(fileUrl(input)).toBe(expected);
});

describe("validateToolRegistry", () => {
  test("accepts a valid tool list", () => {
    expect(() => validateToolRegistry([nvimTool])).not.toThrow();
  });

  test("rejects duplicate tool names", () => {
    const dup: ToolConfig = { ...nvimTool, source: ".shared-configs/other" };
    expect(() => validateToolRegistry([nvimTool, dup])).toThrow("duplicate tool name: nvim");
  });

  test("rejects duplicate tool sources", () => {
    const dup: ToolConfig = { ...nvimTool, name: "other" };
    expect(() => validateToolRegistry([nvimTool, dup])).toThrow(
      "duplicate tool source: .shared-configs/nvim",
    );
  });

  test("rejects duplicate target prefixes per platform", () => {
    const dup: ToolConfig = {
      name: "other",
      source: ".shared-configs/other",
      targets: {
        unix: { targetPrefix: ".config/nvim" },
        windows: { targetPrefix: "AppData/Local/other" },
      },
    };
    expect(() => validateToolRegistry([nvimTool, dup])).toThrow(
      "duplicate target prefix for unix: .config/nvim",
    );
  });
});
