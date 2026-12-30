"""Where a release is put (docs/release-command.md): S3 storage, through the `aws` command.

One class for every place: the storage behind the site and a rehearsal's. They differ in endpoint, bucket, folder and
login, which come from the settings (scripts/release.py), never from this file. A login is a command that prints the key's
ID and its secret on two lines, and on a third, where the settings do not name it, the storage's address. It is run when it
is needed, and what it prints goes to `aws` and nowhere else.
"""
import json
import os
import re
import subprocess
import tempfile


class StoreError(Exception):
    pass


class Changed(StoreError):
    """The object is not what it was when it was read, so it was left alone."""


def login(command, home="."):
    """(key ID, secret, the storage's address or None). A command given as a path is one beside the settings."""
    program = os.path.join(home, command[0]) if "/" in command[0] else command[0]
    try:
        p = subprocess.run([program] + command[1:], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        raise StoreError("the login for the storage cannot be used now") from None
    words = p.stdout.split()
    if p.returncode or len(words) not in (2, 3):
        raise StoreError("the login for the storage cannot be used now")
    return words[0], words[1], words[2] if len(words) == 3 else None


class Store:
    def __init__(self, settings, home="."):
        """settings: bucket, login, endpoint (unless the login prints it); optional region, folder (put before every key), keep (how many
        releases stay), public (each file gets the right to be read by everybody, for storage that needs it)."""
        self.endpoint = settings.get("endpoint")
        self.bucket = settings["bucket"]
        self.folder = settings.get("folder", "").strip("/")
        self.region = settings.get("region", "auto")
        self.public = bool(settings.get("public"))
        self.keep = settings.get("keep")
        self._login = settings["login"], home
        self._env = None

    def __str__(self):
        return "/".join(p for p in (self.bucket, self.folder) if p)

    def key(self, name):
        return "%s/%s" % (self.folder, name) if self.folder else name

    def aws(self, *args):
        if self._env is None:
            key, secret, endpoint = login(*self._login)
            self.endpoint = self.endpoint or endpoint
            if not self.endpoint:
                raise StoreError("neither the settings nor the login name the storage's address")
            env = {k: v for k, v in os.environ.items() if not k.startswith("AWS_")}
            # Newer versions of `aws` add checksums that storage other than Amazon's does not all know.
            env.update(AWS_ACCESS_KEY_ID=key, AWS_SECRET_ACCESS_KEY=secret, AWS_DEFAULT_REGION=self.region, AWS_PAGER="",
                       AWS_CONFIG_FILE=os.devnull, AWS_SHARED_CREDENTIALS_FILE=os.devnull, AWS_EC2_METADATA_DISABLED="true",
                       AWS_REQUEST_CHECKSUM_CALCULATION="when_required", AWS_RESPONSE_CHECKSUM_VALIDATION="when_required")
            self._env = env
        return subprocess.run(["aws", "--endpoint-url", self.endpoint, *args], capture_output=True, text=True, env=self._env,
                              stdin=subprocess.DEVNULL, timeout=1800)

    def _must(self, p, what):
        if p.returncode:
            raise StoreError("%s: %s" % (what, (p.stderr or p.stdout).strip().splitlines()[-1] if (p.stderr or p.stdout).strip() else "failed"))
        return p.stdout

    def reachable(self):
        self._must(self.aws("s3api", "list-objects-v2", "--bucket", self.bucket, "--max-items", "1"), "cannot read %s" % self)

    def etag(self, name):
        """What the storage calls the object's present content; None when there is no such object."""
        p = self.aws("s3api", "head-object", "--bucket", self.bucket, "--key", self.key(name))
        if p.returncode and "(404)" in p.stderr:
            return None
        return json.loads(self._must(p, "cannot read %s" % self.key(name)))["ETag"]

    def read(self, name):
        """(bytes, etag), or (None, None) when there is no such object. Any other failure is an error, never "nothing"."""
        etag = self.etag(name)
        if etag is None:
            return None, None
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "o")
            self._must(self.aws("s3api", "get-object", "--bucket", self.bucket, "--key", self.key(name), "--if-match", etag, path),
                       "cannot read %s" % self.key(name))
            with open(path, "rb") as f:
                return f.read(), etag

    def upload(self, name, path, content_type):
        """A file of any size; one over a few MB goes in parts."""
        args = ["s3", "cp", path, "s3://%s/%s" % (self.bucket, self.key(name)), "--content-type", content_type, "--no-progress"]
        if self.public:
            args += ["--acl", "public-read"]
        self._must(self.aws(*args), "upload of %s" % self.key(name))

    def copy(self, name, to, saved_as):
        """The same content under a second name, made inside the storage. A browser saves it as `saved_as`."""
        args = ["s3api", "copy-object", "--bucket", self.bucket, "--copy-source", "%s/%s" % (self.bucket, self.key(name)), "--key", self.key(to),
                "--metadata-directive", "REPLACE", "--content-type", "application/gzip" if to.endswith(".gz") else "application/zip",
                "--content-disposition", 'attachment; filename="%s"' % saved_as, "--cache-control", "no-cache"]
        if self.public:
            args += ["--acl", "public-read"]
        self._must(self.aws(*args), "copy of %s" % self.key(name))

    def download(self, name, path):
        self._must(self.aws("s3", "cp", "s3://%s/%s" % (self.bucket, self.key(name)), path, "--no-progress"), "download of %s" % self.key(name))

    def replace(self, name, data, etag):
        """Write a small object only if it still is what `read` found (etag None: only if there is still none).
        Returns the new etag; raises Changed when somebody else was faster."""
        with tempfile.NamedTemporaryFile() as f:
            f.write(data)
            f.flush()
            args = ["s3api", "put-object", "--bucket", self.bucket, "--key", self.key(name), "--body", f.name,
                    "--content-type", "application/json", "--cache-control", "no-cache"]
            args += ["--if-match", etag] if etag else ["--if-none-match", "*"]
            if self.public:
                args += ["--acl", "public-read"]
            p = self.aws(*args)
        # `aws` cannot word every storage's refusal, so what is there now says whether it was one.
        if p.returncode and self.etag(name) != etag:
            raise Changed("%s was changed by somebody else" % self.key(name))
        return json.loads(self._must(p, "cannot write %s" % self.key(name)))["ETag"]

    def names(self, prefix=""):
        out = self._must(self.aws("s3api", "list-objects-v2", "--bucket", self.bucket, "--prefix", self.key(prefix),
                                  "--query", "Contents[].Key", "--output", "json"), "cannot list %s" % self.key(prefix))
        skip = len(self.key("")) if self.folder else 0
        return [k[skip:] for k in (json.loads(out or "null") or [])]

    def delete(self, name):
        self._must(self.aws("s3api", "delete-object", "--bucket", self.bucket, "--key", self.key(name)), "cannot delete %s" % self.key(name))
