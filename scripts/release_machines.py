"""The machines a release is started on before players get it (docs/own-releases.md), besides this Mac:

  Rented    a DigitalOcean machine for Linux, for the minutes of one run. Everything made for it (the machine, the key to
            log in to it) carries a name that starts with NAME and is deleted when the run ends, also when it fails;
            `sweep` deletes what a run that was cut off left behind.
  Windows   our own PC, over SSH, in the folder the settings name.

Both offer `test(parts, folder)`, which carries the files over, runs scripts/desktop_start_test.py there and brings back
what it found. No login or key of ours is ever sent to them: they get the packages and three scripts.
"""
import json
import os
import shlex
import subprocess
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
NAME = "neon-brass-start-test"
SCRIPTS = ["desktop_start_test.py", "desktop_check.py", "desktop_update_test.py"]


class MachineError(Exception):
    pass


def call(args, timeout, **kw):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL, **kw)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(args, 124, "", "no answer within %d s" % timeout)
    except OSError as e:
        return subprocess.CompletedProcess(args, 127, "", str(e))


def doctl(*args, timeout=60):
    p = call(["doctl", *args, "--output", "json"], timeout)
    if p.returncode:
        raise MachineError("doctl %s: %s" % (" ".join(args[:3]), (p.stderr or p.stdout).strip()[-300:]))
    return json.loads(p.stdout) if p.stdout.strip() else []


def ours():
    """What of ours is at DigitalOcean now: (machines, login keys). Changes nothing."""
    return ([d for d in doctl("compute", "droplet", "list", "--tag-name", NAME) or [] if d["name"].startswith(NAME)],
            [k for k in doctl("compute", "ssh-key", "list") or [] if k["name"].startswith(NAME)])


def sweep():
    """Delete every machine and login key of ours that is still there. Returns how many. Only one run goes at a time
    (scripts/release.py holds a lock), so whatever is found belongs to a run that has ended."""
    machines, keys = ours()
    for d in machines:
        doctl("compute", "droplet", "delete", str(d["id"]), "--force")
    for k in keys:
        doctl("compute", "ssh-key", "delete", str(k["id"]), "--force")
    return len(machines) + len(keys)


class Remote:
    """What both have in common: ssh, scp and the start test itself."""
    platform = ""

    def ssh(self, command, timeout):
        return call(["ssh", *self.options, self.host, command], timeout)

    def copy(self, sources, target, timeout=900):
        p = call(["scp", "-q", "-r", *self.options, *sources, target], timeout)
        if p.returncode:
            raise MachineError("copying to or from the %s machine: %s" % (self.platform, p.stderr.strip()[-300:]))

    def test(self, args, files, out):
        """args: for desktop_start_test.py, with bare file names; files: carried over; out: a folder here."""
        self.copy([os.path.join(HERE, s) for s in SCRIPTS] + files, "%s:%s/" % (self.host, self.folder))
        p = self.ssh(self.command(args), 1500)
        os.makedirs(out, exist_ok=True)
        with open(os.path.join(out, "output.log"), "w") as f:
            f.write(p.stdout + p.stderr)
        there = "%s:%s/out/" % (self.host, self.folder)
        self.copy([there + "result.json"], out, 120)
        call(["scp", "-q", *self.options, *[there + n for n in ("start.log", "update.log", "start.json", "update.json", "menu.png")], out], 120)  # to read, if there
        with open(os.path.join(out, "result.json")) as f:
            return json.load(f)


class Rented(Remote):
    platform = "linux"
    folder = "/root/nb"

    def __init__(self, settings):
        self.size = settings.get("size", "s-8vcpu-16gb")
        self.region = settings.get("region", "nyc3")
        self.image = settings.get("image", "ubuntu-24-04-x64")

    def __enter__(self):
        self._dir = tempfile.TemporaryDirectory()
        try:
            return self._start()
        except BaseException:
            self.__exit__()
            raise

    def _start(self):
        name = "%s-%s" % (NAME, time.strftime("%Y%m%d-%H%M%S"))
        key = os.path.join(self._dir.name, "key")
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", name, "-f", key], check=True)
        # Without a key of its own DigitalOcean would mail a password to the owner of the account.
        made = doctl("compute", "ssh-key", "import", name, "--public-key-file", key + ".pub")
        first_boot = os.path.join(self._dir.name, "first-boot.yaml")
        with open(first_boot, "w") as f:
            f.write("#cloud-config\npackage_update: true\npackages: [xvfb, mesa-vulkan-drivers, libgl1, libxcursor1, libxinerama1, "
                    "libxi6, libxrandr2, libxkbcommon0]\nruncmd: [[mkdir, -p, %s]]\n" % self.folder)
        d = doctl("compute", "droplet", "create", name, "--size", self.size, "--region", self.region, "--image", self.image,
                  "--ssh-keys", str(made[0]["id"]), "--tag-name", NAME, "--user-data-file", first_boot, "--wait", timeout=300)[0]
        address = next(n["ip_address"] for n in d["networks"]["v4"] if n["type"] == "public")
        self.host = "root@" + address
        self.options = ["-i", key, "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8",
                        "-o", "StrictHostKeyChecking=accept-new", "-o", "UserKnownHostsFile=" + os.path.join(self._dir.name, "hosts")]
        end = time.time() + 180
        while self.ssh("true", 15).returncode:
            if time.time() > end:
                raise MachineError("the rented machine did not let us in within 3 minutes")
            time.sleep(3)
        p = self.ssh("cloud-init status --wait >/dev/null; command -v xvfb-run && ls -d " + self.folder, 420)
        if p.returncode:
            raise MachineError("the rented machine could not install what a drawing needs: " + (p.stdout + p.stderr)[-300:])
        return self

    def __exit__(self, *_):
        try:
            # Deleting can fail like any request, and a machine that stays costs money.
            for wait in (5, 20, 60, 0):
                try:
                    sweep()
                    break
                except MachineError:
                    if not wait:
                        raise
                    time.sleep(wait)
        finally:
            self._dir.cleanup()

    def command(self, args):
        return "cd %s && xvfb-run -a -s '-screen 0 1600x900x24' python3 desktop_start_test.py --platform=linux --out=out %s" % (
            self.folder, " ".join(shlex.quote(a) for a in args))


class Windows(Remote):
    platform = "windows"
    options = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8"]

    def __init__(self, settings):
        self.host = settings["host"]
        self.root = settings["folder"].replace("\\", "/").rstrip("/")
        self.python = settings.get("python", "python")
        self.folder = self.root + "/run"
        self.draws = settings.get("picture", True)

    def there(self):
        """None when it can be used now, else why not."""
        p = self.ssh('%s -c "import os;os.makedirs(r\'%s\',exist_ok=True);print(\'ready\')"' % (self.python, self.root), 25)
        if p.returncode == 0 and "ready" in p.stdout:
            return None
        return "the Windows PC is off or does not answer" if p.returncode in (124, 255) else "the Windows PC lacks Python or its folder"

    def __enter__(self):
        # The folder of the run before is emptied: it is ours alone, and named here in full.
        p = self.ssh('%s -c "import os,shutil;p=r\'%s\';shutil.rmtree(p,ignore_errors=True);os.makedirs(p)"' % (self.python, self.folder), 120)
        if p.returncode:
            raise MachineError("the folder on the Windows PC could not be made: " + p.stderr.strip()[-300:])
        return self

    def __exit__(self, *_):
        self.ssh('%s -c "import shutil;shutil.rmtree(r\'%s\',ignore_errors=True)"' % (self.python, self.folder), 120)

    def command(self, args):
        extra = [] if self.draws else ["--no-picture"]
        return 'cmd /c "cd /d %s && %s desktop_start_test.py --platform=windows --out=out %s"' % (
            self.folder.replace("/", "\\"), self.python, " ".join(args + extra))
