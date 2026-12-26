import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, posix, relative, resolve, sep } from "node:path";
import { resolveSourceStateRoot } from "./chezmoi-paths";
import { tools } from "./tools.config";

const cwd = resolve(import.meta.dir, "..");
const sourceRoot = resolveSourceStateRoot(cwd);
const source = relative(cwd, sourceRoot).split(sep).join("/");
const generated = [".shared-configs.json", ".chezmoiremove"].map(name => posix.join(source, name));
// Source directories where users may keep ordinary chezmoi files beside the shared ones.
const sourceRoots = tools.flatMap(({ targets }) =>
  Object.values(targets).map(({ targetPrefix }) => posix.join(source, targetPrefix.replace(/^\./, "dot_"))),
);

test("the deployment registry covers the shared tools and points to existing source directories", () => {
  const shared = readdirSync(resolve(sourceRoot, ".shared-configs"), { withFileTypes: true });
  const directories = shared.filter(entry => entry.isDirectory()).map(entry => entry.name);
  const registered = new Set(tools.map(tool => tool.source));
  expect(directories.filter(name => !registered.has(`.shared-configs/${name}`))).toEqual([]);
  const missing = [...registered].filter(path =>
    !statSync(resolve(sourceRoot, path), { throwIfNoEntry: false })?.isDirectory(),
  );
  expect(missing).toEqual([]);
});

// chezmoi reads the file only from the directory that it is pointed at, and worktree-dev.ts points
// it at the source state. Older versions can delete that whole directory.
test("both possible source directories require the same chezmoi version", () => {
  const version = (dir: string) => readFileSync(join(dir, ".chezmoiversion"), "utf8");
  expect(version(sourceRoot)).toBe(version(cwd));
});

test("the Git index contains sources, never the generated file list or removal manifest", () => {
  const files = execFileSync("git", ["ls-files", "-z", "--", ...generated], { cwd });
  expect(files.toString().split("\0").filter(Boolean)).toEqual([]);
});

test("tracked Bun tests stay under the discovery root in bunfig.toml", () => {
  const tracked = execFileSync("git", ["ls-files", "-z"], { cwd, encoding: "utf8" }).split("\0");
  const testFile = /[._](?:test|spec)\.(?:[cm]?[jt]s|[jt]sx)$/;
  expect(tracked.filter(file => testFile.test(file) && !file.startsWith("scripts/"))).toEqual([]);
});

test("Git ignores generated files and chezmoi deploys only the intended platform's files", () => {
  const temp = mkdtempSync(join(tmpdir(), "shared-tool-layout-"));
  const repo = join(temp, "repo");
  const dest = join(temp, "dest");
  const config = join(temp, "config.toml");
  const probe = "layout-probe.txt";
  try {
    mkdirSync(join(repo, source), { recursive: true });
    mkdirSync(dest);
    copyFileSync(join(cwd, ".gitignore"), join(repo, ".gitignore"));
    copyFileSync(join(cwd, ".chezmoiroot"), join(repo, ".chezmoiroot"));
    copyFileSync(join(sourceRoot, ".chezmoiignore"), join(repo, source, ".chezmoiignore"));
    execFileSync("git", ["init", "--quiet", "--template=", repo]);

    const files = sourceRoots.map(root => posix.join(root, probe));
    for (const file of [...files, ...generated]) {
      mkdirSync(dirname(join(repo, file)), { recursive: true });
      writeFileSync(join(repo, file), "");
    }
    for (const file of files) writeFileSync(join(repo, file), "probe\n");
    const visible = execFileSync("git", [
      "ls-files", "--others", "--exclude-per-directory=.gitignore", "--", ...files, ...generated,
    ], { cwd: repo, encoding: "utf8" });
    expect(visible.trim().split("\n").sort()).toEqual(files.sort());

    for (const os of ["linux", "darwin", "windows"]) {
      writeFileSync(config, `[data.chezmoi]\nos = "${os}"\n`);
      const managed = execFileSync("chezmoi", [
        "--config", config, "--source", repo, "--destination", dest,
        "--cache", join(temp, "cache"), "--persistent-state", join(temp, "state.boltdb"),
        "managed", "--include=files",
      ], { encoding: "utf8" });
      const platform = os === "windows" ? "windows" : "unix";
      const expected = tools.map(tool => posix.join(tool.targets[platform].targetPrefix, probe));
      const paths = managed.trim().split(/\r?\n/).filter(Boolean).map(path => path.split(sep).join("/"));
      expect(paths.sort()).toEqual(expected.sort());
    }
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});
