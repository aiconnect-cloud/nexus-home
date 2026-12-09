#!/usr/bin/env python3
"""Run a command under a kernel-owned lock on a stable, never-unlinked inode."""
import fcntl
import json
import os
import subprocess
import sys
import time


def main():
    path, busy_code, *command = sys.argv[1:]
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    descriptor = os.open(path, os.O_CREAT | os.O_RDWR, 0o600)
    try:
        deadline = time.monotonic() + 5
        while True:
            try:
                fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    print(json.dumps({"ok": False, "errorCode": busy_code}))
                    return 1
                time.sleep(0.02)
        # The worker inherits the locked descriptor. Killing only this helper
        # cannot release the lock while protected work is still running.
        try:
            return subprocess.call(command, pass_fds=(descriptor,))
        except FileNotFoundError:
            print(json.dumps({"ok": False, "errorCode": "HARNESS_UNAVAILABLE"}))
            return 1
    finally:
        os.close(descriptor)


if __name__ == "__main__":
    sys.exit(main())
