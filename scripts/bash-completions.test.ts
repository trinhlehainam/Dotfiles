import { expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const bash = process.platform === "win32" ? null : Bun.which("bash");
const major = bash ? Number(Bun.spawnSync([bash, "-c", "echo $BASH_VERSINFO"]).stdout.toString()) : 0;
const fzf = Bun.which("fzf");
const source = readFileSync(resolve(import.meta.dir, "../home/dot_bashrc"), "utf8");
// Older Bash loads every completion at startup.
const lazyTest = test.skipIf(major < 5);

/** Builds an isolated HOME and a fake Homebrew prefix, both with spaces in their paths. */
function fixture({ tools = ["brew", "uv", "uvx", "fnm"], realFzf = false } = {}) {
  const root = mkdtempSync(join(tmpdir(), "bash completions-"));
  const home = join(root, "home");
  const prefix = join(root, "brew prefix");
  const bin = join(prefix, "bin");
  const completions = join(prefix, "etc/bash_completion.d");
  const loads = join(root, "loads");
  const fnmDirectory = join(home, ".local/share/fnm");
  for (const directory of [bin, completions, fnmDirectory, join(prefix, "etc/profile.d")]) {
    mkdirSync(directory, { recursive: true });
  }
  writeFileSync(loads, "");
  writeFileSync(join(home, ".bashrc"), source.replaceAll("/home/linuxbrew/.linuxbrew/bin/brew", `'${bin}/brew'`));
  const command = (name: string, body: string) => {
    const file = join(name === "fnm" ? fnmDirectory : bin, name);
    writeFileSync(file, `#!/bin/sh\n${body}\n`);
    chmodSync(file, 0o755);
  };
  // Startup integrations that are irrelevant here.
  for (const name of ["starship", "zoxide", "atuin", "fzf"]) command(name, ":");
  if (realFzf) {
    rmSync(join(bin, "fzf"));
    symlinkSync(fzf!, join(bin, "fzf"));
  }
  const generated = (name: string) =>
    `echo ${name} >>"$LOADS"; echo '_${name}() { COMPREPLY=($(compgen -W "${name}-first" -- "$2")); }; complete -F _${name} ${name}'`;
  if (tools.includes("brew")) {
    command("brew", `case "$1" in --prefix) echo "$PREFIX" ;; shellenv) echo 'export PATH="$PREFIX/bin:$PATH"' ;; esac`);
  }
  if (tools.includes("uv")) command("uv", generated("uv"));
  if (tools.includes("uvx")) command("uvx", generated("uvx"));
  if (tools.includes("fnm")) command("fnm", `[ "$1" = env ] || { ${generated("fnm")}; }`);
  const env = {
    HOME: home, PREFIX: prefix, LOADS: loads, PATH: `${bin}:/usr/bin:/bin`,
    TERM: "dumb", HISTFILE: "/dev/null", LC_ALL: "C",
  };
  const run = (args: string[], input = "") => {
    const result = Bun.spawnSync([bash!, "--noprofile", "--rcfile", join(home, ".bashrc"), ...args], {
      cwd: home, env, stdin: Buffer.from(input), timeout: 20_000,
    });
    return result.stdout.toString() + result.stderr.toString();
  };
  return {
    home, prefix, run,
    completion(name: string, body: string) {
      writeFileSync(join(completions, name), `echo ${name} >>"$LOADS"\n${body}\n`);
      return join(completions, name);
    },
    loads: () => readFileSync(loads, "utf8").split("\n").filter(Boolean),
    /** Types each line followed by TAB into one interactive shell and returns the edited lines. */
    tab(lines: string[], setup = "") {
      const output = run(["-i"], [
        `${setup}\n`,
        // vi insert mode is the shell's default, so bind the reporting key there.
        `bind -m vi-insert -x '"\\C-x": echo "@@$READLINE_LINE@@"; READLINE_LINE='\n`,
        ...lines.map((line) => `${line}\t\x18`),
        "\nexit\n",
      ].join(""));
      expect(output).not.toContain("no completion specification");
      return [...output.matchAll(/^.*?@@(.*?)@@$/gm)].map((match) => match[1]).filter((line) => !line!.startsWith("$"));
    },
    close() { rmSync(root, { recursive: true, force: true }); },
  };
}

const words = (name: string, list: string, commands = name) =>
  `_${name}() { COMPREPLY=($(compgen -W "${list}" -- "$2")); }\ncomplete -F _${name} ${commands}`;

lazyTest("completions load on the first TAB and stay loaded", () => {
  const f = fixture();
  try {
    f.completion("alpha", words("alpha", "alpha-first"));
    // Registers a command that has no file of its own.
    f.completion("multi", words("multi", "multi-first", "multi other-name"));
    // Uses a function and a variable from a file that sorts after it.
    f.completion("needs", `_needs() { _shared "$2"; }\ncomplete -o nospace -F _needs needs`);
    f.completion("shared", `shared_words="shared-first"\n_shared() { COMPREPLY=($(compgen -W "$shared_words" -- "$1")); }\ncomplete -F _shared shared`);
    f.completion("broken", "complete -F _broken broken\nif then");
    chmodSync(f.completion("unreadable", words("unreadable", "never")), 0o000);

    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual([]);

    expect(f.tab([
      "other-name mul", "other-name mul", "needs sha", "alpha alp", "uv uv-", "uv uv-", "uvx uvx-", "fnm fnm-",
    ])).toEqual([
      "other-name multi-first ", "other-name multi-first ", "needs shared-first", "alpha alpha-first ",
      "uv uv-first ", "uv uv-first ", "uvx uvx-first ", "fnm fnm-first ",
    ]);
    const loads = f.loads();
    expect(loads.filter((name) => name === "alpha")).toHaveLength(1);
    expect(loads.filter((name) => name === "uv")).toHaveLength(1);
  } finally { f.close(); }
});

lazyTest("the first TAB works for a backslash or a full path", () => {
  const f = fixture();
  try {
    f.completion("alpha", words("alpha", "alpha-first"));
    expect(f.tab(["\\alpha alp"])).toEqual(["\\alpha alpha-first "]);
    expect(f.tab(["/opt/bin/alpha alp"])).toEqual(["/opt/bin/alpha alpha-first "]);
    expect(f.tab(["\\uv uv-"])).toEqual(["\\uv uv-first "]);
  } finally { f.close(); }
});

lazyTest("files that cannot be deferred safely load at startup", () => {
  const f = fixture();
  try {
    f.completion("table", `declare -A table=([key]=table-first)\n_table() { COMPREPLY=("\${table[key]}"); }\ncomplete -F _table table`);
    f.completion("dynamic", `_dynamic() { COMPREPLY=(dynamic-first); }\nfor name in dynamic; do complete -F _dynamic "$name"; done`);
    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual(["dynamic", "table"]);
    expect(f.tab(["table t", "dynamic d"])).toEqual(["table table-first ", "dynamic dynamic-first "]);
  } finally { f.close(); }
});

lazyTest("indented and readonly declarations load at startup, function queries do not", () => {
  const f = fixture();
  try {
    f.completion("indented", `if true; then\n\tdeclare -A map=([key]=indented-first)\nfi\n_indented() { COMPREPLY=("\${map[key]}"); }\ncomplete -F _indented indented`);
    f.completion("constant", `readonly constant_word=constant-first\n_constant() { COMPREPLY=("$constant_word"); }\ncomplete -F _constant constant`);
    f.completion("query", `_query() { if declare -F _query >/dev/null; then COMPREPLY=(query-first); fi; }\ncomplete -F _query query`);
    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual(["constant", "indented"]);
    expect(f.tab(["indented i", "constant c", "query q"]))
      .toEqual(["indented indented-first ", "constant constant-first ", "query query-first "]);
  } finally { f.close(); }
});

lazyTest("files whose functions a startup file uses also load at startup", () => {
  const f = fixture();
  try {
    f.completion("deep", words("deep", "deep-first"));
    f.completion("helper", `function _helper { _deep "$@"; }\ncomplete -F _helper helper`);
    f.completion("table", `declare -A table=()\n_table() { _helper "$@"; }\ncomplete -F _table table`);
    f.completion("unrelated", words("unrelated", "never"));
    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual(["deep", "helper", "table"]);
    expect(f.tab(["table deep"])).toEqual(["table deep-first "]);
  } finally { f.close(); }
});

lazyTest("later aliases and completions are not affected by deferred files", () => {
  const f = fixture();
  try {
    f.completion("alpha", `_alpha() { grep -q x <<<x && COMPREPLY=(alpha-first); }\ncomplete -F _alpha alpha`);
    f.completion("mine", words("mine", "from-homebrew"));
    expect(f.tab(["alpha alp", "mine from"], "alias grep=false; complete -W from-user mine"))
      .toEqual(["alpha alpha-first ", "mine from-user "]);
  } finally { f.close(); }
});

lazyTest("nested shells and Homebrew's own bash-completion still work", () => {
  const f = fixture();
  try {
    f.completion("alpha", words("alpha", "alpha-first"));
    const nested = f.run(["-ic", `"$BASH" --noprofile --rcfile "$HOME/.bashrc" -ic 'complete -p alpha uv'`]);
    expect(nested).toContain("complete -F __lazy_brew_completion alpha");
    expect(nested).toContain("complete -F __lazy_tool_completion uv");

    writeFileSync(join(f.prefix, "etc/profile.d/bash_completion.sh"), "complete -W from-loader alpha\n");
    expect(f.run(["-ic", "complete -p alpha"])).toContain("complete -W 'from-loader' alpha");
  } finally { f.close(); }
});

lazyTest("missing tools register nothing", () => {
  const f = fixture({ tools: [] });
  try {
    f.completion("alpha", words("alpha", "alpha-first"));
    const output = f.run(["-ic", "complete -p | grep __lazy_; echo done"]);
    expect(output).not.toContain("-F __lazy_");
    expect(output).toContain("done");
  } finally { f.close(); }
});

test.skipIf(major < 5 || !fzf)("fzf keeps wrapping deferred completions", () => {
  const f = fixture({ realFzf: true });
  try {
    // fzf wraps `bat` and `ssh` by default.
    f.completion("bat", words("bat", "bat-first"));
    f.completion("ssh", words("ssh", "ssh-first"));
    expect(f.tab(["bat bat-", "bat bat-", "ssh ssh-"])).toEqual(["bat bat-first ", "bat bat-first ", "ssh ssh-first "]);
    const output = f.run(["-ic", `__lazy_brew_completion bat "" bat; complete -p bat ssh; echo "$_fzf_orig_completion_bat"`]);
    expect(output).toContain("complete -F _fzf_path_completion bat");
    expect(output).toContain("_fzf_complete_ssh ssh");
    expect(output).toContain("#_bat");
  } finally { f.close(); }
});
