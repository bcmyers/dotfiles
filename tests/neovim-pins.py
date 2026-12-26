"""Use the packaged Neovim, a local upstream, and one persistent data directory."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

loader = Path("files/nvim/plugins.lua").resolve()
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    env = dict(HOME=str(home), PATH=os.environ["PATH"], GIT_CONFIG_NOSYSTEM="1",
               GIT_ALLOW_PROTOCOL="file", LOADER=str(loader))
    # Parse both complete generated init files without starting network plugins.
    compile_init = home / "compile.lua"
    compile_init.write_text("assert(loadfile(arg[1]))")
    for generation in sys.argv[2:]:
        init = Path(generation) / "home-files/.config/nvim/init.lua"
        subprocess.run([sys.argv[1], "--headless", "-u", "NONE", "-i", "NONE", "-l",
                        str(compile_init), str(init)], check=True, timeout=15, env=env)

    repo = home / "windsurf.vim"
    (repo / "plugin").mkdir(parents=True)

    def git(*args):
        return subprocess.check_output(["git", *args], cwd=repo, env=env, text=True).strip()

    git("init", "-q")
    git("config", "user.name", "Fixture")
    git("config", "user.email", "test@example.invalid")
    commits = {}
    def commit(name):
        (repo / "plugin/test.lua").write_text(f'vim.g.loaded_fixture = "{name}"\n')
        git("add", ".")
        git("commit", "-qm", name)
        commits[name] = git("rev-parse", "HEAD")

    config = home / ".config/nvim"
    config.mkdir(parents=True)
    driver = home / "test.lua"
    driver.write_text("""
local spec = { name = "windsurf.vim", src = vim.env.SRC, version = vim.env.PIN }
local ok, err = pcall(assert(loadfile(vim.env.LOADER)), { spec })
if vim.env.OFFLINE == "yes" then
  assert(not ok and tostring(err):find("Failed to synchronize", 1, true), tostring(err))
  assert(vim.g.loaded_fixture == nil)
  assert(not vim.o.runtimepath:find(spec.name, 1, true))
else
  assert(ok, tostring(err))
  assert(vim.g.loaded_fixture == vim.env.EXPECTED, tostring(vim.g.loaded_fixture))
end
""")
    def start(name, offline="no"):
        rev = commits[name]
        src = repo.as_uri()
        pin = dict(src=src, rev=rev, version=f"'{rev}'")
        (config / "nvim-pack-lock.json").write_text(json.dumps({"plugins": {"windsurf.vim": pin}}))
        subprocess.run([sys.argv[1], "--headless", "-u", "NONE", "-i", "NONE", "-l", str(driver)],
                       check=True, timeout=45, env=dict(env, SRC=src, PIN=rev, EXPECTED=name, OFFLINE=offline))

    commit("first")
    start("first")
    commit("second")  # absent from the first clone
    unavailable = home / "unavailable"
    repo.rename(unavailable)
    start("second", offline="yes")
    unavailable.rename(repo)
    start("second")
    start("first")
print("Verified install, unavailable update without stale code, recovery and rollback.")
