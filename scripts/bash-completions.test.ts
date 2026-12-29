import { expect, test } from "bun:test";
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const bash = process.platform === "win32" ? null : Bun.which("bash");
const fzf = Bun.which("fzf");
const sourceRoot = resolve(import.meta.dir, "../home");
const source = readFileSync(join(sourceRoot, "dot_bashrc"), "utf8");
const toolCompletions = join(sourceRoot, "dot_local/share/bash-completion/completions");
const system = "/usr/share/bash-completion/bash_completion";
// bash-completion finds and loads the deferred files.
const lazyTest = test.skipIf(!bash || !existsSync(system));

/** Builds an isolated HOME and a fake Homebrew prefix with a space in its path. bash-completion 2.11 cannot read a HOME with spaces. */
function fixture({ tools = ["brew", "uv", "uvx", "fnm"], realFzf = false, bashCompletion = true } = {}) {
  const root = mkdtempSync(join(tmpdir(), "bash-completions-"));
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
  let bashrc = source.replaceAll("/home/linuxbrew/.linuxbrew/bin/brew", `'${bin}/brew'`);
  if (!bashCompletion) bashrc = bashrc.replaceAll(system, "/missing").replaceAll("/etc/bash_completion ", "/missing ");
  writeFileSync(join(home, ".bashrc"), bashrc);
  cpSync(toolCompletions, join(home, ".local/share/bash-completion/completions"), { recursive: true });
  mkdirSync(join(home, ".config/bash/bash-completion"), { recursive: true });
  symlinkSync(completions, join(home, ".config/bash/bash-completion/completions"));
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
  const env: Record<string, string> = {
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
    home, prefix, run, env, command,
    /** Adds a completion file and, by default, the Homebrew command it is named after. */
    completion(name: string, body: string, hasCommand = true) {
      if (hasCommand) command(name, ":");
      writeFileSync(join(completions, name), `echo ${name} >>"$LOADS"\n${body}\n`);
      return join(completions, name);
    },
    loads: () => readFileSync(loads, "utf8").split("\n").filter(Boolean),
    /** Types each line followed by TAB into one interactive shell and returns the edited lines. */
    tab(lines: string[], setup = "") {
      const output = run(["-i"], [
        `${setup}\n`,
        // Report the edited line. The shell defaults to vi insert mode.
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
    f.completion("multi", words("multi", "multi-first", "multi other-name"));
    f.completion("broken", "complete -F _broken broken\nif then");
    chmodSync(f.completion("unreadable", words("unreadable", "never")), 0o000);
    // bash-completion registers a generic completion for `nohup` at startup.
    f.completion("nohup", words("nohup", "nohup-first"));

    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual([]);

    expect(f.tab([
      "alpha alp", "alpha alp", "\\alpha alp", "multi mul", "other-name mul", "nohup noh",
      "uv uv-", "uv uv-", "uvx uvx-", "fnm fnm-",
    ])).toEqual([
      "alpha alpha-first ", "alpha alpha-first ", "\\alpha alpha-first ", "multi multi-first ",
      "other-name multi-first ", "nohup nohup-first ",
      "uv uv-first ", "uv uv-first ", "uvx uvx-first ", "fnm fnm-first ",
    ]);
    expect(f.loads()).toEqual(["alpha", "multi", "nohup", "uv", "uvx", "fnm"]);
  } finally { f.close(); }
});

lazyTest("uv completions ignore a broken project and keep explicit relative config paths", () => {
  const f = fixture();
  try {
    mkdirSync(join(f.home, "project"));
    writeFileSync(join(f.home, "project/uv.toml"), "broken = [");
    writeFileSync(join(f.home, "project/explicit.toml"), "offline = true");
    for (const name of ["uv", "uvx"]) {
      f.command(name, `[ ! -f uv.toml ] || [ "$UV_NO_CONFIG" = 1 ] || exit 2
        [ -r "$UV_CONFIG_FILE" ] || exit 2
        echo 'complete -W ${name}-first ${name}'`);
    }
    expect(f.tab(["uv uv-", "uvx uvx-"], "cd project; export UV_CONFIG_FILE=explicit.toml")).toEqual([
      "uv uv-first ", "uvx uvx-first ",
    ]);
  } finally { f.close(); }
});

lazyTest("a failed generator cannot install a partial script or block later attempts", () => {
  const f = fixture();
  try {
    f.command("uv", `if [ ! -f attempted ]; then
        touch attempted
        echo 'complete -W partial uv'
        exit 2
      fi
      echo 'complete -W ready uv'`);
    expect(f.tab(["uv par", "uv rea"])).toEqual(["uv par", "uv ready "]);
  } finally { f.close(); }
});

for (const variable of ["XDG_DATA_HOME", "BASH_COMPLETION_USER_DIR"]) {
  lazyTest(`tool completions still work when ${variable} redirects the loader`, () => {
    const f = fixture();
    try {
      f.env[variable] = join(f.home, "other");
      expect(f.tab(["uv uv-", "uvx uvx-", "fnm fnm-"])).toEqual([
        "uv uv-first ", "uvx uvx-first ", "fnm fnm-first ",
      ]);
      expect(f.loads()).toEqual(["fnm", "uv", "uvx"]);
    } finally { f.close(); }
  });
}

lazyTest("a completion directory containing spaces works with older bash-completion", () => {
  const f = fixture();
  try {
    f.env.BASH_COMPLETION_USER_DIR = join(f.home, "other data");
    cpSync(toolCompletions, join(f.env.BASH_COMPLETION_USER_DIR, "completions"), { recursive: true });
    expect(f.tab(["uv uv-"])).toEqual(["uv uv-first "]);
  } finally { f.close(); }
});

lazyTest("only tools missing their wrapper in the selected directory load at startup", () => {
  const f = fixture();
  try {
    f.env.XDG_DATA_HOME = join(f.home, "other");
    f.env.BASH_COMPLETION_USER_DIR = join(f.home, ".local/share/bash-completion");
    rmSync(join(f.env.BASH_COMPLETION_USER_DIR, "completions/uvx.bash"));
    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual(["uvx"]);
  } finally { f.close(); }
});

lazyTest("files not named after a Homebrew command load at startup", () => {
  const f = fixture();
  try {
    f.completion("gamma-completion.bash", words("gamma", "gamma-first"), false);
    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual(["gamma-completion.bash"]);
    expect(f.tab(["gamma gam"])).toEqual(["gamma gamma-first "]);
  } finally { f.close(); }
});

lazyTest("nested shells keep one Homebrew entry in XDG_DATA_DIRS", () => {
  const f = fixture();
  try {
    const output = f.run(["-ic", `export XDG_DATA_DIRS; "$BASH" --noprofile --rcfile "$HOME/.bashrc" -ic 'echo "dirs=$XDG_DATA_DIRS"'`]);
    expect(output).toContain(`dirs=${f.home}/.config/bash:/usr/local/share:/usr/share\n`);
  } finally { f.close(); }
});

lazyTest("Homebrew's own bash-completion is still preferred", () => {
  const f = fixture();
  try {
    writeFileSync(join(f.prefix, "etc/profile.d/bash_completion.sh"), "complete -W from-loader alpha\n");
    expect(f.run(["-ic", "complete -p alpha"])).toContain("complete -W 'from-loader' alpha");
  } finally { f.close(); }
});

test.skipIf(!bash)("everything loads at startup without bash-completion", () => {
  const f = fixture({ bashCompletion: false });
  try {
    f.completion("alpha", words("alpha", "alpha-first"));
    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual(["alpha", "fnm", "uv", "uvx"]);
  } finally { f.close(); }
});

lazyTest("Homebrew files load at startup when the link is missing", () => {
  const f = fixture();
  try {
    rmSync(join(f.home, ".config/bash/bash-completion/completions"));
    f.completion("alpha", words("alpha", "alpha-first"));
    f.run(["-ic", ":"]);
    expect(f.loads()).toEqual(["alpha"]);
  } finally { f.close(); }
});

lazyTest("completing a tool that is not installed does nothing", () => {
  const f = fixture({ tools: [] });
  try {
    expect(f.tab(["uv uv-", "uv uv-", "fnm fnm-"])).toEqual(["uv uv-", "uv uv-", "fnm fnm-"]);
  } finally { f.close(); }
});

test.skipIf(!bash || !existsSync(system) || !fzf)("fzf wraps completions that load later", () => {
  const f = fixture({ realFzf: true });
  try {
    // fzf wraps `bat` by default.
    f.completion("bat", words("bat", "bat-first"));
    expect(f.tab(["bat bat-", "bat bat-"])).toEqual(["bat bat-first ", "bat bat-first "]);
  } finally { f.close(); }
});
