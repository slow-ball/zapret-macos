"""Read metadata only. Run after install on macOS."""
import stat
from pathlib import Path

root = Path("/opt/zapret-macos")
daemons = Path("/Library/LaunchDaemons")
paths = [root, root / "zapret.sh", root / "lib", root / "nfqws",
         root / "nfqws/run.sh", root / "nfqws/bin", root / "nfqws/bin/utunws",
         daemons / "com.zapret-macos.nfqws.plist"]
paths.extend(root / "nfqws/bin" / name for name in ("flowseal.dylib", "zapret-tg", "VERSION"))
paths.extend((root / "nfqws/flowseal").glob("*.lua"))
paths.extend((root / "lib").glob("*.sh"))
paths.extend(daemons.glob("com.zapret-macos.*.plist"))
for path in set(paths):
    info = path.lstat()
    assert info.st_uid == 0 and not info.st_mode & 0o022 and not stat.S_ISLNK(info.st_mode), path
secret = root / "telegram/secret"
if secret.exists() or secret.is_symlink():
    info = secret.lstat()
    assert stat.S_ISREG(info.st_mode) and info.st_uid == 0 and not info.st_mode & 0o037, secret
print(f"Verified ownership and POSIX modes of {len(set(paths))} runtime paths")
