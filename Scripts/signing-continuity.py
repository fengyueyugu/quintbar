#!/usr/bin/env python3
"""Compare the OS-generated designated requirements of two real app bundles."""
import argparse
import pathlib
import re
import subprocess
import sys


def code(*args, check=True):
    return subprocess.run(["/usr/bin/codesign", *map(str,args)], capture_output=True, text=True, check=check)


def requirement(bundle, allow_untrusted_local=False):
    verify = code("--verify", "--strict", "--deep", bundle, check=False)
    if verify.returncode != 0:
        combined = verify.stdout + verify.stderr
        if not (allow_untrusted_local and "CSSMERR_TP_NOT_TRUSTED" in combined):
            raise subprocess.CalledProcessError(verify.returncode, verify.args, verify.stdout, verify.stderr)
    result = code("-d", "-r-", bundle)
    match = re.search(r"^(?:#\s*)?designated => (.+)$", result.stdout + result.stderr, re.M)
    if not match:
        raise ValueError("无法读取指定签名要求")
    return match.group(1)


def identifier(bundle):
    result = code("-d", "-vv", bundle)
    match = re.search(r"^Identifier=(.+)$", result.stdout + result.stderr, re.M)
    return match.group(1).strip() if match else ""


def is_non_devid_req(req):
    return "apple generic" not in req and "subject.OU" not in req


def compare(old, new, migration=False):
    local_migration_allowed = (migration
                               and identifier(old) == "local.quintbar.app"
                               and identifier(new) == "local.quintbar.app")
    components = ["", "Contents/PlugIns/QuintBarFinder.appex", "Contents/Helpers/QuintBarTouch",
                  "Contents/Helpers/QuintBarFan", "Contents/Helpers/QuintBarFanService"]
    for relative in components:
        a,b=old/relative,new/relative
        if relative and not a.exists(): continue
        req=requirement(a, allow_untrusted_local=local_migration_allowed)
        if not b.exists(): raise ValueError("候选包缺少组件 " + relative)
        new_req=requirement(b, allow_untrusted_local=False)
        if code("--verify", "--strict", "-R", "="+req, b, check=False).returncode:
            if migration and req.startswith("cdhash ") and identifier(a) == identifier(b):
                print((relative or "QuintBar") + "：旧版本为按构建绑定的临时签名，此次需要迁移。")
                continue
            if (local_migration_allowed
                    and identifier(a) == identifier(b)
                    and is_non_devid_req(req)
                    and is_non_devid_req(new_req)):
                print((relative or "QuintBar") + "：本地源码签名证书已变更（本机重编译迁移），升级后若权限未继承请重新确认。")
                continue
            raise ValueError("候选包未满足旧版身份要求 " + (relative or "QuintBar"))
        print((relative or "QuintBar") + "：系统签名要求匹配")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--allow-adhoc-migration", action="store_true")
    parser.add_argument("old", type=pathlib.Path)
    parser.add_argument("new", type=pathlib.Path)
    args = parser.parse_args()
    try: compare(args.old,args.new,args.allow_adhoc_migration)
    except (ValueError,subprocess.CalledProcessError) as err: sys.exit(str(err))
