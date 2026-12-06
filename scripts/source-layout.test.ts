import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { resolve, relative, posix } from "node:path";
import { resolveSourceStateRoot } from "./chezmoi-paths";
import { tools } from "./tools.config";

const cwd = resolve(import.meta.dir, "..");
const sourceRoot = resolveSourceStateRoot(cwd);

test("every shared tool has a deployment configuration", () => {
  const shared = readdirSync(resolve(sourceRoot, ".shared-configs"), { withFileTypes: true });
  const directories = shared.filter(entry => entry.isDirectory()).map(entry => entry.name);
  const registered = new Set(tools.map(tool => tool.source));
  expect(directories.filter(name => !registered.has(`.shared-configs/${name}`))).toEqual([]);
});

test("the Git index contains sources, never generated wrappers or the removal manifest", () => {
  const source = relative(cwd, sourceRoot);
  const generated = tools.flatMap(({ targets }) =>
    Object.values(targets).map(({ wrapperRoot }) => posix.join(source, wrapperRoot)),
  );
  generated.push(posix.join(source, ".chezmoiremove"));
  const files = execFileSync("git", ["ls-files", "-z", "--", ...generated], { cwd });
  expect(files.toString().split("\0").filter(Boolean)).toEqual([]);
});
