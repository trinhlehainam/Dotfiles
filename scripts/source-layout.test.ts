import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve, posix } from "node:path";
import { tools } from "./tools.config";

test("the Git index contains sources, never generated wrappers or the removal manifest", () => {
  const cwd = resolve(import.meta.dir, "..");
  const source = readFileSync(resolve(cwd, ".chezmoiroot"), "utf8").trim();
  const generated = tools.flatMap(({ targets }) =>
    Object.values(targets).map(({ wrapperRoot }) => posix.join(source, wrapperRoot)),
  );
  generated.push(posix.join(source, ".chezmoiremove"));
  const files = execFileSync("git", ["ls-files", "-z", "--", ...generated], { cwd });
  expect(files.toString().split("\0").filter(Boolean)).toEqual([]);
});
